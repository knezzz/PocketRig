// Pocket Rig Scheduler: the process macOS asks about when a scheduled run opens a
// project in Documents, Desktop or Downloads. It runs the schedules script as its
// child and waits, because the access lasts only as long as this process does.
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  static const char allowed[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-";
  // One schedule id and nothing else: never a path or a command.
  if (argc != 2 || !*argv[1] || strspn(argv[1], allowed) != strlen(argv[1])) return 64;
  const char *home = getenv("HOME");
  char script[PATH_MAX];
  if (!home || snprintf(script, sizeof script, "%s/.config/pocketrig/schedules/run.sh", home) >= (int)sizeof script) return 78;
  setenv("POCKETRIG_HELPER", "1", 1);
  pid_t child = fork();
  if (child < 0) return 71;
  if (child == 0) {
    execl("/bin/sh", "sh", script, argv[1], (char *)0);
    _exit(127);
  }
  int status;
  while (waitpid(child, &status, 0) < 0)
    if (errno != EINTR) return 71;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 70;
}
