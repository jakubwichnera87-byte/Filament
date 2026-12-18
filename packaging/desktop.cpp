// Minimal host for the official Flutter Windows C embedder. All plugin calls
// in this build use the Dart registrant (DPAPI, path_provider) or direct FFI.
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include "flutter_windows.h"
#include "../windows/runner/resource.h"

static FlutterDesktopViewControllerRef controller;
static HWND child;
static LRESULT CALLBACK windowProc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp) {
  LRESULT result;
  if (controller && FlutterDesktopViewControllerHandleTopLevelWindowProc(
          controller,hwnd,msg,wp,lp,&result)) return result;
  switch (msg) {
    case WM_GETMINMAXINFO: {
      auto limits=reinterpret_cast<MINMAXINFO*>(lp);
      limits->ptMinTrackSize={480,540};
      return 0;
    }
    case WM_DPICHANGED: {
      auto r=reinterpret_cast<RECT*>(lp);
      SetWindowPos(hwnd,nullptr,r->left,r->top,r->right-r->left,r->bottom-r->top,
                   SWP_NOZORDER|SWP_NOACTIVATE);
      return 0;
    }
    case WM_SIZE:
      if(child)MoveWindow(child,0,0,LOWORD(lp),HIWORD(lp),TRUE);
      return 0;
    case WM_SETFOCUS:
      if(child)SetFocus(child);
      return 0;
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(hwnd,msg,wp,lp);
}

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,LPWSTR,int show) {
  // Autostart and manual launch can overlap. Keep one writer per session.
  HANDLE instanceLock = CreateMutexW(nullptr, FALSE, L"Local\\pl.nitka.Filament");
  if (instanceLock && GetLastError() == ERROR_ALREADY_EXISTS) {
    CloseHandle(instanceLock);
    if (HWND window = FindWindowW(nullptr, L"Filament")) {
      if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
      SetForegroundWindow(window);
    }
    return 0;
  }

  CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
  WNDCLASSW cls{};
  cls.hInstance=instance;
  cls.hIcon=LoadIconW(instance,MAKEINTRESOURCEW(IDI_APP_ICON));
  cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
  cls.lpfnWndProc=windowProc;
  cls.lpszClassName=L"FilamentMonitor";
  RegisterClassW(&cls);
  auto hwnd=CreateWindowExW(0,cls.lpszClassName,L"Filament",
      WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN,CW_USEDEFAULT,CW_USEDEFAULT,
      1280,850,nullptr,nullptr,instance,nullptr);
  if (!hwnd) return 1;
  FlutterDesktopEngineProperties cfg{};
  cfg.assets_path=L"data\\flutter_assets";
  cfg.icu_data_path=L"data\\icudtl.dat";
  cfg.aot_library_path=L"data\\app.so";
  auto engine=FlutterDesktopEngineCreate(&cfg);
  RECT r;
  GetClientRect(hwnd,&r);
  if(engine)controller=FlutterDesktopViewControllerCreate(r.right,r.bottom,engine);
  if(!controller) {
    MessageBoxW(hwnd,L"Nie udało się uruchomić silnika Flutter.",L"Filament",MB_ICONERROR);
    return 2;
  }
  child=FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller));
  SetParent(child,hwnd);
  MoveWindow(child,0,0,r.right,r.bottom,TRUE);
  ShowWindow(hwnd,show);
  SetFocus(child);
  FlutterDesktopViewControllerForceRedraw(controller);
  MSG msg;
  while(GetMessageW(&msg,nullptr,0,0)>0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  FlutterDesktopViewControllerDestroy(controller);
  CoUninitialize();
  return 0;
}
