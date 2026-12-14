#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <dbghelp.h>

#include <csignal>
#include <cstdlib>
#include <cstdint>
#include <cwchar>
#include <exception>
#include <filesystem>
#include <string>
#include <vector>

#include <crtdbg.h>
#include <eh.h>

#include "flutter_window.h"
#include "utils.h"

#pragma comment(lib, "Dbghelp.lib")

namespace {

std::wstring g_log_directory;

std::wstring GetDateStamp() {
  SYSTEMTIME time{};
  GetLocalTime(&time);
  wchar_t value[16]{};
  swprintf_s(value, L"%04u-%02u-%02u", time.wYear, time.wMonth, time.wDay);
  return value;
}

std::wstring GetTimestamp() {
  SYSTEMTIME time{};
  GetLocalTime(&time);
  wchar_t value[40]{};
  swprintf_s(value, L"%04u-%02u-%02u %02u:%02u:%02u.%03u",
             time.wYear, time.wMonth, time.wDay, time.wHour, time.wMinute,
             time.wSecond, time.wMilliseconds);
  return value;
}

void EnsureLogDirectory() {
  if (!g_log_directory.empty()) return;

  // Resolve the directory containing this process executable. Do not use
  // LOCALAPPDATA, TEMP, or the current working directory for diagnostics.
  std::vector<wchar_t> executable_path(32768, L'\0');
  const DWORD length = GetModuleFileNameW(
      nullptr, executable_path.data(),
      static_cast<DWORD>(executable_path.size()));
  if (length == 0 || length >= executable_path.size()) return;

  try {
    const auto executable =
        std::filesystem::path(std::wstring(executable_path.data(), length));
    const auto directory =
        executable.parent_path() / L"logs" / GetDateStamp();
    std::error_code error;
    std::filesystem::create_directories(directory, error);
    if (!error) g_log_directory = directory.wstring();
  } catch (...) {
    // Diagnostics must never prevent the application from starting.
  }
}

void NativeLog(const std::wstring& message) {
  EnsureLogDirectory();
  if (g_log_directory.empty()) return;

  const auto path =
      (std::filesystem::path(g_log_directory) / L"windows-runner.log").wstring();
  HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA,
                            FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                            OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;

  const std::wstring line = L"[" + GetTimestamp() + L"] " + message + L"\r\n";
  DWORD written = 0;
  WriteFile(file, line.data(),
            static_cast<DWORD>(line.size() * sizeof(wchar_t)), &written,
            nullptr);
  FlushFileBuffers(file);
  CloseHandle(file);
}

LONG g_crash_dump_written = 0;

void WriteCrashDump(EXCEPTION_POINTERS* exception) {
  if (exception == nullptr ||
      InterlockedCompareExchange(&g_crash_dump_written, 1, 0) != 0) {
    return;
  }

  EnsureLogDirectory();
  if (g_log_directory.empty()) {
    NativeLog(L"Crash minidump unavailable: log directory is unavailable.");
    return;
  }

  SYSTEMTIME time{};
  GetLocalTime(&time);
  wchar_t filename[96]{};
  swprintf_s(filename, L"crash-%04u%02u%02u-%02u%02u%02u-%03u.dmp",
             time.wYear, time.wMonth, time.wDay, time.wHour, time.wMinute,
             time.wSecond, time.wMilliseconds);
  const auto dump_path =
      (std::filesystem::path(g_log_directory) / filename).wstring();
  HANDLE dump = CreateFileW(dump_path.c_str(), GENERIC_WRITE, 0, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (dump == INVALID_HANDLE_VALUE) {
    NativeLog(L"Could not create crash minidump.");
    return;
  }

  MINIDUMP_EXCEPTION_INFORMATION info{};
  info.ThreadId = GetCurrentThreadId();
  info.ExceptionPointers = exception;
  info.ClientPointers = FALSE;
  const BOOL written = MiniDumpWriteDump(
      GetCurrentProcess(), GetCurrentProcessId(), dump,
      MiniDumpWithThreadInfo, &info, nullptr, nullptr);
  CloseHandle(dump);
  NativeLog(written ? L"Crash minidump written."
                    : L"MiniDumpWriteDump failed.");
}

LONG WINAPI NativeVectoredExceptionHandler(EXCEPTION_POINTERS* exception) {
  const DWORD code =
      exception != nullptr && exception->ExceptionRecord != nullptr
          ? exception->ExceptionRecord->ExceptionCode
          : 0;
  // MSVC raises this first-chance exception to name threads. It is
  // expected and handled by the runtime, so it is not useful crash telemetry.
  if (code == 0x406D1388) {
    return EXCEPTION_CONTINUE_SEARCH;
  }

  wchar_t message[128]{};
  swprintf_s(message, L"VECTORED WINDOWS EXCEPTION: 0x%08lX", code);
  NativeLog(message);

  // Avoid generating dumps for ordinary, handled first-chance exceptions.
  if (code == EXCEPTION_ACCESS_VIOLATION ||
      code == EXCEPTION_IN_PAGE_ERROR ||
      code == EXCEPTION_STACK_OVERFLOW ||
      code == EXCEPTION_ILLEGAL_INSTRUCTION ||
      code == EXCEPTION_INT_DIVIDE_BY_ZERO) {
    WriteCrashDump(exception);
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

LONG WINAPI NativeCrashHandler(EXCEPTION_POINTERS* exception) {
  const DWORD code =
      exception != nullptr && exception->ExceptionRecord != nullptr
          ? exception->ExceptionRecord->ExceptionCode
          : 0;
  wchar_t message[128]{};
  swprintf_s(message, L"UNHANDLED WINDOWS EXCEPTION: 0x%08lX", code);
  NativeLog(message);
  WriteCrashDump(exception);
  return EXCEPTION_EXECUTE_HANDLER;
}

void InvalidParameterHandler(const wchar_t* expression,
                             const wchar_t* function,
                             const wchar_t* file, unsigned int line,
                             uintptr_t) {
  (void)expression;
  (void)function;
  (void)file;
  (void)line;
  NativeLog(L"CRT invalid parameter handler invoked.");
}

void PureCallHandler() {
  NativeLog(L"CRT pure virtual function call handler invoked.");
}

void TerminateHandler() {
  NativeLog(L"C++ std::terminate handler invoked.");
  ExitProcess(3);
}

void SignalHandler(int signal) {
  wchar_t message[96]{};
  swprintf_s(message, L"CRT signal handler invoked: %d", signal);
  NativeLog(message);
  std::_Exit(128 + signal);
}

void InstallNativeDiagnostics() {
  EnsureLogDirectory();
  SetUnhandledExceptionFilter(NativeCrashHandler);
  AddVectoredExceptionHandler(1, NativeVectoredExceptionHandler);
  _set_invalid_parameter_handler(InvalidParameterHandler);
  _set_purecall_handler(PureCallHandler);
  std::set_terminate(TerminateHandler);
  std::signal(SIGABRT, SignalHandler);
  std::signal(SIGFPE, SignalHandler);
  std::signal(SIGILL, SignalHandler);
  std::signal(SIGSEGV, SignalHandler);
  NativeLog(L"Windows runner process started.");
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  InstallNativeDiagnostics();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  NativeLog(L"Initializing COM.");
  const HRESULT com_result = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  NativeLog(com_result == S_OK || com_result == S_FALSE
                ? L"COM initialized."
                : L"COM initialization returned a failure code.");

  NativeLog(L"Creating Flutter Dart project.");
  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  NativeLog(L"Passing launch arguments to Flutter (values are not logged).");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  NativeLog(L"Creating Flutter window.");
  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"medialog_photo", origin, size)) {
    NativeLog(L"FATAL: Flutter window creation failed.");
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  // Flutter or a native plugin may replace the process exception filter.
  // Reinstall ours after engine/window initialization.
  SetUnhandledExceptionFilter(NativeCrashHandler);
  NativeLog(L"Flutter window created; entering Windows message loop.");

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  NativeLog(L"Windows message loop ended; application is exiting.");
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
