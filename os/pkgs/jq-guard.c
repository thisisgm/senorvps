// jq for agents: Blood's jq, except for what it answers differently. Dates, and programs or modules in files, go to the usual jq.
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
  static const char *const dates[] = { "strf", "strp", "mktime", "localtime", "gmtime", "import", "include" };
  const char *tool = BLOOD_JQ;
  for (int i = 1; i < argc; i++) {
    const char *a = argv[i];
    for (unsigned k = 0; k < sizeof dates / sizeof *dates; k++) if (strstr(a, dates[k])) tool = USUAL_JQ;
    if (!strncmp(a, "--from-file", 11) || !strncmp(a, "--library-path", 14)) tool = USUAL_JQ;
    if (a[0] == '-' && a[1] != '-' && strpbrk(a, "fL")) tool = USUAL_JQ;
  }
  execv(tool, argv);
  return 127;
}
