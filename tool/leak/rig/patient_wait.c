// Dart waits for any child of the process, so on Linux it takes the exit of the
// gsettings that the app's Rust side started, and the app believes that setting
// the proxy failed. This leaves those to the thread that started them, which is
// the only way to see the other paths while the app still has that fault.
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

pid_t wait(int *status) {
  for (;; usleep(500)) {
    siginfo_t child = {0};
    if (waitid(P_ALL, 0, &child, WEXITED | WNOWAIT) < 0) continue;
    char path[64], name[32] = "";
    snprintf(path, sizeof path, "/proc/%d/comm", (int)child.si_pid);
    FILE *file = fopen(path, "r");
    if (!file) continue;
    if (!fgets(name, sizeof name, file)) name[0] = 0;
    fclose(file);
    if (strncmp(name, "gsettings", 9) == 0) continue;
    pid_t taken = waitpid(child.si_pid, status, 0);
    if (taken > 0) return taken;
  }
}
