#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <tlhelp32.h>

#include <algorithm>
#include <optional>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "rust_api.h"
#include "utils.h"

// The installer and the uninstaller run this after killing the app, whose exit
// path is what normally turns the system proxy off.
constexpr char kClearStaleProxyArgument[] = "--clear-stale-proxy";

constexpr wchar_t kPortableFamilyName[] = L"Local\\flclash.portable.active.v1";
enum class ArtifactState { absent, present, unknown };

std::optional<std::wstring> CurrentBundleDirectory() {
  std::vector<wchar_t> path(32768);
  const DWORD length = GetModuleFileNameW(nullptr, path.data(),
                                          static_cast<DWORD>(path.size()));
  if (length == 0 || length >= path.size()) return std::nullopt;
  const std::wstring executable(path.data(), length);
  const auto separator = executable.find_last_of(L"\\/");
  if (separator == std::wstring::npos) return std::nullopt;
  return executable.substr(0, separator + 1);
}

ArtifactState BundleArtifact(const std::wstring& directory,
                            const wchar_t* name) {
  const auto attributes = GetFileAttributesW((directory + name).c_str());
  if (attributes != INVALID_FILE_ATTRIBUTES) return ArtifactState::present;
  const DWORD error = GetLastError();
  if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PATH_NOT_FOUND) {
    return ArtifactState::unknown;
  }
  WIN32_FIND_DATAW entry{};
  const HANDLE listing = FindFirstFileW((directory + L"*").c_str(), &entry);
  if (listing == INVALID_HANDLE_VALUE) return ArtifactState::unknown;
  do {
    const int match = CompareStringOrdinal(entry.cFileName, -1, name, -1, TRUE);
    if (match == 0 || match == CSTR_EQUAL) {
      FindClose(listing);
      return match == CSTR_EQUAL ? ArtifactState::present : ArtifactState::unknown;
    }
  } while (FindNextFileW(listing, &entry));
  const DWORD read_error = GetLastError();
  FindClose(listing);
  return read_error == ERROR_NO_MORE_FILES ? ArtifactState::absent
                                          : ArtifactState::unknown;
}

bool PortableFamilyInactive() {
  const HANDLE existing = OpenMutexW(SYNCHRONIZE, FALSE, kPortableFamilyName);
  if (existing) {
    CloseHandle(existing);
    return false;
  }
  return GetLastError() == ERROR_FILE_NOT_FOUND;
}

bool CanRunInstalledCleanup() {
  const auto directory = CurrentBundleDirectory();
  return directory &&
         BundleArtifact(*directory, L"FlClash.portable") == ArtifactState::absent &&
         BundleArtifact(*directory, L"portable-data") == ArtifactState::absent &&
         PortableFamilyInactive();
}

bool NoOtherKnownFlClashProcess() {
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return false;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  bool clear = false;
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID != GetCurrentProcessId()) {
        const int app = CompareStringOrdinal(entry.szExeFile, -1,
                                              L"FlClash.exe", -1, TRUE);
        const int core = CompareStringOrdinal(entry.szExeFile, -1,
                                               L"FlClashCore.exe", -1, TRUE);
        if (app == 0 || core == 0 || app == CSTR_EQUAL || core == CSTR_EQUAL) {
          CloseHandle(snapshot);
          return false;
        }
      }
    } while (Process32NextW(snapshot, &entry));
    clear = GetLastError() == ERROR_NO_MORE_FILES;
  }
  CloseHandle(snapshot);
  return clear;
}

bool ClaimPortableFamilyIfNeeded() {
  const auto directory = CurrentBundleDirectory();
  if (!directory) return false;
  const auto marker = BundleArtifact(*directory, L"FlClash.portable");
  if (marker == ArtifactState::unknown) return false;
  if (marker == ArtifactState::absent) return PortableFamilyInactive();
  SetLastError(ERROR_SUCCESS);
  const HANDLE lease = CreateMutexW(nullptr, FALSE, kPortableFamilyName);
  const DWORD error = GetLastError();
  if (!lease) return false;
  if (error == ERROR_ALREADY_EXISTS || !NoOtherKnownFlClashProcess()) {
    CloseHandle(lease);
    return false;
  }
  // The handle stays open until process teardown.
  return true;
}

bool ClearStaleProxy() {
  if (!CanRunInstalledCleanup()) return false;
  const auto clear_stale_proxy =
      RustApiFunction<bool (*)()>("flclash_clear_stale_proxy");
  return clear_stale_proxy != nullptr && clear_stale_proxy();
}

HWND FindRunningWindow() {
  const auto find_running_window =
      RustApiFunction<HWND (*)()>("flclash_find_running_window");
  return find_running_window == nullptr ? nullptr : find_running_window();
}

void ForwardLinks(HWND window) {
  if (const auto forward_links =
          RustApiFunction<void (*)(HWND)>("flclash_forward_links")) {
    forward_links(window);
  }
}

void ActivateWindow(HWND window) {
  if (const auto activate_window =
          RustApiFunction<void (*)(HWND)>("flclash_activate_window")) {
    activate_window(window);
  }
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  if (std::find(command_line_arguments.begin(), command_line_arguments.end(),
                kClearStaleProxyArgument) != command_line_arguments.end()) {
    return ClearStaleProxy() ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  if (HWND running = FindRunningWindow()) {
    ForwardLinks(running);
    ActivateWindow(running);
    return EXIT_SUCCESS;
  }
  if (!ClaimPortableFamilyIfNeeded()) {
    MessageBoxW(nullptr,
                L"Unable to verify a safe FlClash launch. Close other FlClash "
                L"instances and use separate writable installed and portable "
                L"folders, then restart.",
                L"FlClash", MB_OK | MB_ICONERROR);
    return EXIT_FAILURE;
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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"FlClash", origin, size)) {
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
