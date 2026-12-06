#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// 視窗標題「阿舍雲端硬碟」與視窗類別（win32_window.cpp 的 kWindowClassName）。
constexpr const wchar_t kWindowTitle[] = L"阿舍雲端硬碟";
constexpr const wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

// 同一個使用者只能開一個：兩個同時開會共用同一份傳輸佇列（transfers.json），互相蓋掉。
constexpr const wchar_t kSingleInstanceMutex[] =
    L"Local\\io.github.arthurdrive.arthurDriveApp.SingleInstance";

// 已經開著的那一個叫到前面（縮在系統匣、縮到最小也一樣）。
void BringExistingWindowToFront() {
  HWND existing = nullptr;
  // 剛開的那一個可能還沒建好視窗：等一下下再找。
  for (int i = 0; i < 20 && existing == nullptr; ++i) {
    existing = ::FindWindowW(kWindowClass, kWindowTitle);
    if (existing == nullptr) ::Sleep(100);
  }
  if (existing == nullptr) return;
  if (::IsIconic(existing)) {
    ::ShowWindow(existing, SW_RESTORE);
  } else if (!::IsWindowVisible(existing)) {
    ::ShowWindow(existing, SW_SHOW);
  }
  ::SetForegroundWindow(existing);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  HANDLE single_instance =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutex);
  if (single_instance != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    BringExistingWindowToFront();
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
    if (single_instance != nullptr) ::CloseHandle(single_instance);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance != nullptr) {
    ::ReleaseMutex(single_instance);
    ::CloseHandle(single_instance);
  }
  return EXIT_SUCCESS;
}
