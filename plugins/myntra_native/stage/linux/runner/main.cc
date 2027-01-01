#include "my_application.h"

#include <dlfcn.h>

#include <filesystem>

static const MyntraNativeTable* open_native() {
  std::error_code error;
  const auto program = std::filesystem::read_symlink("/proc/self/exe", error);
  const auto library = program.parent_path() / MYNTRA_NATIVE_LINUX_LIBRARY;
  void* handle = dlopen(library.c_str(), RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    return nullptr;
  }
  const auto table = reinterpret_cast<MyntraNativeTableFunction>(
      dlsym(handle, MYNTRA_NATIVE_TABLE));
  return table == nullptr ? nullptr : table(MYNTRA_NATIVE_VERSION, "stage");
}

int main(int argc, char** argv) {
  const MyntraNativeTable* native = open_native();
  if (native == nullptr) {
    g_printerr("the installation is not whole\n");
    return 70;
  }
  const int32_t code = native->early();
  if (code != -1) {
    return code;
  }
  g_autoptr(MyApplication) app = my_application_new(native);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
