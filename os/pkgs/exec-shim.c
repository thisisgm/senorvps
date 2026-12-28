// Compiled exec shims for the agent's common commands, avoiding a shell on every call.
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(SHIM_HOME)
#ifndef SHIM_NAME
#error "SHIM_NAME is required for SHIM_HOME"
#endif
#ifndef SHIM_FALLBACK
#error "SHIM_FALLBACK is required for SHIM_HOME"
#endif

static int same_file(const struct stat *target, const char *path) {
  struct stat other;
  return stat(path, &other) == 0 &&
         other.st_dev == target->st_dev && other.st_ino == target->st_ino;
}

static int is_self(const char *path) {
  struct stat target;
  return stat(path, &target) == 0 && same_file(&target, "/proc/self/exe");
}

static int is_python_shim(const char *path, const char *home) {
  struct stat target;
  if (stat(path, &target) != 0) return 0;
  if (same_file(&target, "/proc/self/exe") ||
      same_file(&target, "/run/current-system/sw/bin/python") ||
      same_file(&target, "/run/current-system/sw/bin/python3"))
    return 1;
  char shim[strlen(home) + sizeof("/.local/bin/python3")];
  snprintf(shim, sizeof shim, "%s/.local/bin/python", home);
  if (same_file(&target, shim)) return 1;
  snprintf(shim, sizeof shim, "%s/.local/bin/python3", home);
  if (same_file(&target, shim)) return 1;

  char sibling[PATH_MAX + sizeof("python3")];
  ssize_t len = readlink("/proc/self/exe", sibling, PATH_MAX);
  if (len < 0 || len == PATH_MAX) return 0;
  sibling[len] = '\0';
  char *name = strrchr(sibling, '/');
  if (!name) return 0;
  strcpy(name + 1, "python");
  if (same_file(&target, sibling)) return 1;
  strcpy(name + 1, "python3");
  return same_file(&target, sibling);
}

int main(int argc, char **argv) {
  if (argc < 1 || !argv[0]) return 127;
  const char *home = getenv("HOME");
  if (home && *home) {
    int is_python = strcmp(SHIM_NAME, "python") == 0 || strcmp(SHIM_NAME, "python3") == 0;
    size_t cap = strlen(home) + sizeof("/.local/share/node-shims/") + strlen(SHIM_NAME) + 1;
    char *path = malloc(cap);
    if (path) {
      if (is_python) {
        snprintf(path, cap, "%s/.local/share/python/bin/%s", home, SHIM_NAME);
        if (access(path, X_OK) == 0 && !is_python_shim(path, home)) {
          argv[0] = path;
          execv(path, argv);
        }
      } else {
        snprintf(path, cap, "%s/.local/share/node-shims/%s", home, SHIM_NAME);
        if (access(path, X_OK) == 0 && !is_self(path)) {
          argv[0] = path;
          execv(path, argv);
        }
        snprintf(path, cap, "%s/.local/bin/%s", home, SHIM_NAME);
        if (access(path, X_OK) == 0 && !is_self(path)) {
          argv[0] = path;
          execv(path, argv);
        }
      }
      free(path);
    }
  }
  argv[0] = (char *)SHIM_FALLBACK;
  execv(SHIM_FALLBACK, argv);
  return 127;
}
#elif defined(SHIM_PODMAN)
#ifndef SHIM_PODMAN_BIN
#error "SHIM_PODMAN_BIN is required for SHIM_PODMAN"
#endif

static int bypass(const char *a1, const char *a2) {
  if (a1[0] == '-') return 1;
  if (strncmp(a1, "unshare", 7) == 0) return 1;
  if (strncmp(a1, "mount", 5) == 0) return 1;
  if (strncmp(a1, "unmount", 7) == 0) return 1;
  if (strncmp(a1, "umount", 6) == 0) return 1;
  if (strncmp(a1, "auto-update", 11) == 0) return 1;
  if (strcmp(a1, "system") == 0 &&
      (strcmp(a2, "service") == 0 || strcmp(a2, "migrate") == 0 || strcmp(a2, "reset") == 0 ||
       strcmp(a2, "renumber") == 0))
    return 1;
  return 0;
}

static char *runtime_socket(void) {
  const char *runtime = getenv("XDG_RUNTIME_DIR");
  char fallback[64];
  const char *base = runtime;
  if (!base || !*base) {
    snprintf(fallback, sizeof fallback, "/run/user/%lu", (unsigned long)getuid());
    base = fallback;
  }
  size_t cap = strlen(base) + sizeof("/podman/podman.sock");
  char *path = malloc(cap);
  if (!path) return NULL;
  snprintf(path, cap, "%s/podman/podman.sock", base);
  return path;
}

int main(int argc, char **argv) {
  if (argc < 1 || !argv[0]) return 127;
  const char *a1 = argc > 1 ? argv[1] : "";
  const char *a2 = argc > 2 ? argv[2] : "";
  if (!bypass(a1, a2)) {
    const char *host = getenv("CONTAINER_HOST");
    if (!host || !*host) {
      char *socket = runtime_socket();
      if (socket) {
        struct stat st;
        if (stat(socket, &st) == 0 && S_ISSOCK(st.st_mode)) {
          size_t cap = strlen(socket) + sizeof("unix://");
          char *value = malloc(cap);
          if (value) {
            snprintf(value, cap, "unix://%s", socket);
            setenv("CONTAINER_HOST", value, 1);
            free(value);
          }
        }
        free(socket);
      }
    }
  }
  argv[0] = (char *)SHIM_PODMAN_BIN;
  execv(SHIM_PODMAN_BIN, argv);
  return 127;
}
#else
#error "build exec-shim.c with SHIM_HOME or SHIM_PODMAN"
#endif
