#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "myntra_native.h"
#include "utils.h"

static const MyntraNativeTable* OpenNative() {
  std::wstring path(32768, L'\0');
  path.resize(::GetModuleFileNameW(nullptr, path.data(),
                                   static_cast<DWORD>(path.size())));
  path.resize(path.find_last_of(L'\\') + 1);
  path += MYNTRA_NATIVE_WINDOWS_LIBRARY;
  HMODULE library = ::LoadLibraryExW(
      path.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (library == nullptr) {
    return nullptr;
  }
  const auto table = reinterpret_cast<MyntraNativeTableFunction>(
      ::GetProcAddress(library, MYNTRA_NATIVE_TABLE));
  return table == nullptr ? nullptr : table(MYNTRA_NATIVE_VERSION, "stage");
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const MyntraNativeTable* native = OpenNative();
  if (native == nullptr) {
    return 70;
  }
  const int32_t code = native->early();
  if (code != -1) {
    return code;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  if (native->claim() == 1) {
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, native);
  // Hidden, and the library puts it where it belongs before anybody sees it.
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(900, 640);
  if (!window.Create(L"Myntra Stage", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
