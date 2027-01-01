#ifndef MYNTRA_NATIVE_H_
#define MYNTRA_NATIVE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Everything runs on the main thread. Load the library by the full path of the
   copy inside the installation, and never unload it. */

#define MYNTRA_NATIVE_VERSION 1u
#define MYNTRA_NATIVE_TABLE "myntra_native_table"
#define MYNTRA_NATIVE_MAC_LIBRARY "myntra_native.framework/myntra_native"
#define MYNTRA_NATIVE_WINDOWS_LIBRARY L"myntra_native.dll"
#define MYNTRA_NATIVE_LINUX_LIBRARY "lib/libmyntra_native.so"

typedef struct MyntraNativeTable {
  uint32_t version;
  uint32_t size;
  /* The first thing the program does. -1 goes on; anything else is the exit code
     of a program that has already done what it was started for. */
  int32_t (*early)(void);
  /* macOS, in applicationWillFinishLaunching. */
  void (*app_will_launch)(void);
  /* Windows, before there is a window. 1 leaves: another Myntra has taken over. */
  int32_t (*claim)(void);
  /* Linux, for every command line. `activation` may be null. */
  void (*deliver)(const char* const* arguments, int32_t count,
                  const char* activation);
  /* Once the window and the Flutter view in it are made, still hidden. NSWindow and
     NSView, HWND, or GtkWindow and GtkWidget. 0 when it did not work. */
  int32_t (*attach_window)(void* window, void* view);
  /* macOS, when the Dock icon is clicked or the app is opened again. */
  void (*reopen)(void);
  /* macOS, in applicationShouldTerminate, with kAEQuitReason or 0. 1 answers
     later, 0 may quit now. */
  int32_t (*quit_asked)(int32_t reason);
} MyntraNativeTable;

/* Null when the program and the library do not belong together, which means the
   installation is not whole. `edition` is "concord", "standard" or "stage". */
typedef const MyntraNativeTable* (*MyntraNativeTableFunction)(
    uint32_t version, const char* edition);

#ifdef __cplusplus
}
#endif

#endif
