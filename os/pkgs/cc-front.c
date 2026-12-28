// C compiler and linker front for agents: calls the unwrapped tools directly and
// falls back to the full Nix wrappers for build-system style environments and flags.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifndef WRAPPER_DIR
#error "WRAPPER_DIR is required"
#endif
#ifndef BINUTILS_WRAPPER_DIR
#error "BINUTILS_WRAPPER_DIR is required"
#endif
#ifndef RAW_GCC
#error "RAW_GCC is required"
#endif
#ifndef RAW_GXX
#error "RAW_GXX is required"
#endif
#ifndef RAW_LD
#error "RAW_LD is required"
#endif
#ifndef RAW_BINUTILS_BIN
#error "RAW_BINUTILS_BIN is required"
#endif
#ifndef GLIBC_LIB
#error "GLIBC_LIB is required"
#endif
#ifndef GLIBC_INCLUDE
#error "GLIBC_INCLUDE is required"
#endif
#ifndef GCC_LIB
#error "GCC_LIB is required"
#endif
#ifndef DYNAMIC_LINKER
#error "DYNAMIC_LINKER is required"
#endif
#ifndef EXPECTED_LDFLAGS
#error "EXPECTED_LDFLAGS is required"
#endif

extern char **environ;

static int env_allowed(const char *entry) {
  static const char rpath[] = "NIX_DONT_SET_RPATH";
  if (strncmp(entry, rpath, sizeof rpath - 1) == 0) return 1;
  static const char ldflags[] = "NIX_LDFLAGS=";
  if (strncmp(entry, ldflags, sizeof ldflags - 1) == 0)
    return strcmp(entry + sizeof ldflags - 1, EXPECTED_LDFLAGS) == 0;
  static const char target_ldflags[] = "NIX_LDFLAGS_x86_64_unknown_linux_gnu=";
  if (strncmp(entry, target_ldflags, sizeof target_ldflags - 1) == 0)
    return strcmp(entry + sizeof target_ldflags - 1, EXPECTED_LDFLAGS) == 0;
  static const char aarch64_ldflags[] = "NIX_LDFLAGS_aarch64_unknown_linux_gnu=";
  if (strncmp(entry, aarch64_ldflags, sizeof aarch64_ldflags - 1) == 0)
    return strcmp(entry + sizeof aarch64_ldflags - 1, EXPECTED_LDFLAGS) == 0;
  return 0;
}

static int wrapper_env_polluted(void) {
  static const char *const prefixes[] = {
    "NIX_CFLAGS_",
    "NIX_LDFLAGS_",
    "NIX_DYNAMIC_LINKER",
    "NIX_HARDENING_",
    "NIX_ENFORCE_",
    "NIX_DEBUG",
    "NIX_CC_WRAPPER_",
  };
  for (char **e = environ; e && *e; e++) {
    for (unsigned k = 0; k < sizeof prefixes / sizeof *prefixes; k++)
      if (strncmp(*e, prefixes[k], strlen(prefixes[k])) == 0) {
        if (!env_allowed(*e)) return 1;
        break;
      }
  }
  const char *ldflags = getenv("NIX_LDFLAGS");
  if (ldflags && strcmp(ldflags, EXPECTED_LDFLAGS) != 0) return 1;
  return 0;
}

static int dangerous_arg(const char *a) {
  if (strncmp(a, "-B", 2) == 0) return 1;
  if (strncmp(a, "-static", 7) == 0) return 1;
  if (strcmp(a, "--static") == 0) return 1;
  if (strncmp(a, "-nostdlib", 9) == 0) return 1;
  if (strncmp(a, "-nostdinc", 9) == 0) return 1;
  return a[0] == '@';
}

static int dangerous_args(int argc, char **argv) {
  for (int i = 1; i < argc; i++)
    if (dangerous_arg(argv[i])) return 1;
  return 0;
}

static int header_lang(const char *lang) {
  size_t n = strlen(lang);
  return n > 7 && strcmp(lang + n - 7, "-header") == 0;
}

static int header_file(const char *path) {
  static const char *const suffixes[] = {
    ".h", ".hh", ".H", ".hp", ".hxx", ".hpp", ".HPP", ".h++", ".tcc",
  };
  const char *suffix = strrchr(path, '.');
  if (!suffix) return 0;
  for (unsigned k = 0; k < sizeof suffixes / sizeof *suffixes; k++)
    if (strcmp(suffix, suffixes[k]) == 0) return 1;
  return 0;
}

static int value_option(const char *a) {
  static const char *const names[] = {
    "-Xlinker",    "-Xassembler", "-Xpreprocessor", "-o",          "-MF",
    "-MT",         "-MQ",         "-I",             "-isystem",    "-iquote",
    "-idirafter",  "-include",    "-imacros",       "-D",          "-U",
    "-L",          "-u",          "-T",             "-dumpbase",   "-dumpbase-ext",
    "-dumpdir",
  };
  for (unsigned k = 0; k < sizeof names / sizeof *names; k++)
    if (strcmp(a, names[k]) == 0) return 1;
  return 0;
}

static int compile_only(int argc, char **argv) {
  static const char *const flags[] = {
    "-c", "-S", "-E", "-M", "-MM", "--version", "-dumpmachine", "-dumpversion",
    "-dumpfullversion", "-dumpspecs",
  };
  const char *language = "none";
  int input = 0;
  for (int i = 1; i < argc; i++) {
    const char *a = argv[i];
    if (strcmp(a, "-x") == 0) {
      if (i + 1 < argc) language = argv[++i];
      continue;
    }
    if (strncmp(a, "-x", 2) == 0 && a[2] != '\0') {
      language = a + 2;
      continue;
    }
    if (value_option(a)) {
      if (strcmp(a, "-Xlinker") == 0) input = 1;
      if (i + 1 < argc) i++;
      continue;
    }
    for (unsigned k = 0; k < sizeof flags / sizeof *flags; k++)
      if (strcmp(a, flags[k]) == 0) return 1;
    if (strncmp(a, "-print-", 7) == 0 || strncmp(a, "--print-", 8) == 0) return 1;
    if (strncmp(a, "-l", 2) == 0) {
      input = 1;
      if (a[2] == '\0' && i + 1 < argc) i++;
      continue;
    }
    if (strncmp(a, "-Wl,", 4) == 0) {
      input = 1;
      continue;
    }
    if (a[0] == '-' && a[1] != '\0') continue;
    if (!header_lang(language) && !(strcmp(language, "none") == 0 && header_file(a)))
      input = 1;
  }
  return !input;
}

static const char *base_name(const char *path) {
  const char *slash = strrchr(path, '/');
  return slash ? slash + 1 : path;
}

static int exec_wrapper(const char *name, int is_ld, char **argv) {
  const char *dir = is_ld ? BINUTILS_WRAPPER_DIR : WRAPPER_DIR;
  const char *leaf = name;
  if (!is_ld && strcmp(name, "gcc") != 0 && strcmp(name, "cc") != 0 && strcmp(name, "g++") != 0 &&
      strcmp(name, "c++") != 0)
    leaf = "gcc";
  if (is_ld && strcmp(name, "ld") != 0 && strcmp(name, "ld.bfd") != 0) leaf = "ld";
  size_t cap = strlen(dir) + 1 + strlen(leaf) + 1;
  char *path = malloc(cap);
  if (!path) return 127;
  snprintf(path, cap, "%s/%s", dir, leaf);
  argv[0] = path;
  execv(path, argv);
  return 127;
}

static int version_query(const char *a) {
  return strcmp(a, "--version") == 0 || strcmp(a, "-dumpversion") == 0 ||
         strcmp(a, "-dumpmachine") == 0 || strcmp(a, "-dumpfullversion") == 0 ||
         strcmp(a, "-v") == 0 || strcmp(a, "-V") == 0;
}

static int interpreter_option(const char *option, size_t len) {
  static const char *const names[] = {
    "--dynamic-linker", "-dynamic-linker", "--no-dynamic-linker",
  };
  if (len >= 2 && strncmp(option, "-I", 2) == 0) return 1;
  for (unsigned k = 0; k < sizeof names / sizeof *names; k++) {
    size_t n = strlen(names[k]);
    if (len >= n && strncmp(option, names[k], n) == 0 &&
        (len == n || option[n] == '='))
      return 1;
  }
  return 0;
}

static int explicit_interpreter(int is_ld, int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    const char *arg = argv[i];
    if (is_ld) {
      if (interpreter_option(arg, strlen(arg))) return 1;
    } else if (strncmp(arg, "-Wl,", 4) == 0) {
      const char *option = arg + 4;
      for (;;) {
        size_t len = strcspn(option, ",");
        if (interpreter_option(option, len)) return 1;
        if (!option[len]) break;
        option += len + 1;
      }
    } else if (strcmp(arg, "-Xlinker") == 0 && i + 1 < argc) {
      const char *option = argv[++i];
      if (interpreter_option(option, strlen(option))) return 1;
    }
  }
  return 0;
}

static int fast_compiler(const char *name, const char *raw, int argc, char **argv) {
  if (argc == 2 && version_query(argv[1])) {
    argv[0] = (char *)raw;
    execv(raw, argv);
    return 127;
  }
  int link = !compile_only(argc, argv);
  size_t extra = 5 + (link ? 3 : 0);
  char **out = malloc(((size_t)argc + extra + 1) * sizeof *out);
  if (!out) return exec_wrapper(name, 0, argv);
  size_t j = 0;
  out[j++] = (char *)raw;
  if (link && !explicit_interpreter(0, argc, argv))
    out[j++] = "-Wl,--dynamic-linker=" DYNAMIC_LINKER;
  for (int i = 1; i < argc; i++) out[j++] = argv[i];
  out[j++] = "-B" RAW_BINUTILS_BIN;
  out[j++] = "-B" GLIBC_LIB;
  out[j++] = "-B" GCC_LIB;
  out[j++] = "-idirafter";
  out[j++] = GLIBC_INCLUDE;
  if (link) {
    out[j++] = "-L" GLIBC_LIB;
    out[j++] = "-L" GCC_LIB;
  }
  out[j] = NULL;
  execv(raw, out);
  return 127;
}

static int fast_ld(const char *name, int argc, char **argv) {
  if (argc == 2 && (version_query(argv[1]) || strcmp(argv[1], "--help") == 0)) {
    argv[0] = (char *)RAW_LD;
    execv(RAW_LD, argv);
    return 127;
  }
  static const char *const no_interpreter[] = {
    "--version", "--help", "-r", "--relocatable", "-shared", "--shared",
  };
  int inject = !explicit_interpreter(1, argc, argv);
  for (int i = 1; i < argc && inject; i++)
    for (unsigned k = 0; k < sizeof no_interpreter / sizeof *no_interpreter; k++)
      if (strcmp(argv[i], no_interpreter[k]) == 0) {
        inject = 0;
        break;
      }
  char **out = malloc(((size_t)argc + 4) * sizeof *out);
  if (!out) return exec_wrapper(name, 1, argv);
  size_t j = 0;
  out[j++] = (char *)RAW_LD;
  if (inject) out[j++] = "--dynamic-linker=" DYNAMIC_LINKER;
  for (int i = 1; i < argc; i++) out[j++] = argv[i];
  out[j++] = "-L" GLIBC_LIB;
  out[j++] = "-L" GCC_LIB;
  out[j] = NULL;
  execv(RAW_LD, out);
  return 127;
}

int main(int argc, char **argv) {
  if (argc < 1 || !argv[0]) return 127;
  const char *name = base_name(argv[0]);
  int is_ld = strcmp(name, "ld") == 0 || strcmp(name, "ld.bfd") == 0;
  int is_gxx = strcmp(name, "g++") == 0 || strcmp(name, "c++") == 0;
  int is_gcc = strcmp(name, "gcc") == 0 || strcmp(name, "cc") == 0;

  if (is_ld) {
    if (wrapper_env_polluted() || dangerous_args(argc, argv))
      return exec_wrapper(name, 1, argv);
    return fast_ld(name, argc, argv);
  }
  if (!is_gcc && !is_gxx) return exec_wrapper(name, 0, argv);
  if (wrapper_env_polluted() || dangerous_args(argc, argv))
    return exec_wrapper(name, 0, argv);
  return fast_compiler(name, is_gxx ? RAW_GXX : RAW_GCC, argc, argv);
}
