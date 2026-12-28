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

static int env_present(const char *name) { return getenv(name) != NULL; }

static int wrapper_env_polluted(void) {
  static const char *const names[] = {
    "NIX_CFLAGS_COMPILE",
    "NIX_CFLAGS_COMPILE_FOR_TARGET",
    "NIX_HARDENING_ENABLE",
    "NIX_ENFORCE_PURITY",
    "NIX_DEBUG",
    "NIX_LDFLAGS_FOR_TARGET",
    "NIX_LDFLAGS_BEFORE",
    "NIX_LDFLAGS_AFTER",
  };
  for (unsigned i = 0; i < sizeof names / sizeof *names; i++)
    if (env_present(names[i])) return 1;
  const char *ldflags = getenv("NIX_LDFLAGS");
  if (ldflags && strcmp(ldflags, EXPECTED_LDFLAGS) != 0) return 1;
  static const char prefix[] = "NIX_CC_WRAPPER_TARGET_HOST_";
  for (char **e = environ; e && *e; e++)
    if (strncmp(*e, prefix, sizeof prefix - 1) == 0) return 1;
  return 0;
}

static int dangerous_arg(const char *a) {
  if (strncmp(a, "-B", 2) == 0) return 1;
  if (strncmp(a, "-static", 7) == 0) return 1;
  if (strncmp(a, "-nostdlib", 9) == 0) return 1;
  if (strncmp(a, "-nostdinc", 9) == 0) return 1;
  return a[0] == '@';
}

static int dangerous_args(int argc, char **argv) {
  for (int i = 1; i < argc; i++)
    if (dangerous_arg(argv[i])) return 1;
  return 0;
}

static int compile_only(int argc, char **argv) {
  static const char *const flags[] = {
    "-c", "-S", "-E", "-M", "-MM", "--version", "-dumpmachine", "-dumpversion",
  };
  for (int i = 1; i < argc; i++) {
    const char *a = argv[i];
    for (unsigned k = 0; k < sizeof flags / sizeof *flags; k++)
      if (strcmp(a, flags[k]) == 0) return 1;
    if (strcmp(a, "-v") == 0 && argc == 2) return 1;
    if (strncmp(a, "-print-", 7) == 0 || strncmp(a, "--print-", 8) == 0) return 1;
    if (strncmp(a, "-dump", 5) == 0) return 1;
  }
  return 0;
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

static int fast_compiler(const char *name, int is_ld, const char *raw, int argc, char **argv) {
  int link = !compile_only(argc, argv);
  size_t extra = 4 + (link ? 3 : 0);
  char **out = malloc(((size_t)argc + extra + 1) * sizeof *out);
  if (!out) return exec_wrapper(name, is_ld, argv);
  size_t j = 0;
  out[j++] = (char *)raw;
  for (int i = 1; i < argc; i++) out[j++] = argv[i];
  out[j++] = "-B" RAW_BINUTILS_BIN;
  out[j++] = "-B" GLIBC_LIB;
  out[j++] = "-idirafter";
  out[j++] = GLIBC_INCLUDE;
  if (link) {
    out[j++] = "-L" GLIBC_LIB;
    out[j++] = "-L" GCC_LIB;
    out[j++] = "-Wl,--dynamic-linker=" DYNAMIC_LINKER;
  }
  out[j] = NULL;
  execv(raw, out);
  return 127;
}

static int fast_ld(const char *name, int argc, char **argv) {
  static const char *const no_linker[] = {
    "--version", "-v", "-V", "--help", "-r", "--relocatable", "-shared", "--shared",
  };
  int skip = 0;
  for (int i = 1; i < argc && !skip; i++)
    for (unsigned k = 0; k < sizeof no_linker / sizeof *no_linker; k++)
      if (strcmp(argv[i], no_linker[k]) == 0) {
        skip = 1;
        break;
      }
  if (skip) {
    argv[0] = (char *)RAW_LD;
    execv(RAW_LD, argv);
    return 127;
  }
  char **out = malloc(((size_t)argc + 2) * sizeof *out);
  if (!out) return exec_wrapper(name, 1, argv);
  size_t j = 0;
  out[j++] = (char *)RAW_LD;
  for (int i = 1; i < argc; i++) out[j++] = argv[i];
  out[j++] = "--dynamic-linker=" DYNAMIC_LINKER;
  out[j] = NULL;
  execv(RAW_LD, out);
  return 127;
}

int main(int argc, char **argv) {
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
  return fast_compiler(name, 0, is_gxx ? RAW_GXX : RAW_GCC, argc, argv);
}
