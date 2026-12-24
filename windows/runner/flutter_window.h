#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include <cstdint>
#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |standalone_prompt|: the App Guard prompt the service starts in the
  // person's session (--app-guard-prompt-standalone). It is its own process,
  // talks to the service itself and has no main window behind it.
  explicit FlutterWindow(const flutter::DartProject& project, FlutterWindow* main = nullptr,
                         bool guard_prompt = false, bool standalone_prompt = false,
                         bool gold_widget = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> reminders_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> windows_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> background_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_chrome_;
  std::unique_ptr<FlutterWindow> popup_;
  // App Guard: the password prompt for a frozen app. On the main window,
  // guard_ is the channel Dart drives; on the prompt window it is the
  // prompt's own channel.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> guard_;
  std::unique_ptr<FlutterWindow> guard_popup_;
  flutter::EncodableValue guard_snapshot_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> gold_widget_;
  std::unique_ptr<FlutterWindow> gold_widget_popup_;
  flutter::EncodableValue gold_widget_snapshot_;
  bool is_guard_prompt_ = false;
  bool standalone_prompt_ = false;
  bool is_gold_widget_ = false;
  bool gold_widget_ready_ = false;
  bool gold_widget_positioned_ = false;
  bool gold_widget_topmost_ = true;
  bool close_requested_ = false;
  bool closing_ = false;
  bool guard_ready_ = false;
  bool guard_visible_ = false;
  bool restore_background_ = false;
  FlutterWindow* main_ = nullptr;
  flutter::EncodableValue snapshot_;
  bool popup_ready_ = false;
  bool background_ = false;
  bool quitting_ = false;
  bool quit_requested_ = false;
  bool tray_added_ = false;
  bool session_locked_ = false;
  bool topmost_ = true;
  bool custom_chrome_ = false;
  bool last_chrome_maximized_ = false;
  bool last_chrome_focused_ = true;
  bool chrome_state_emitted_ = false;
  bool chrome_is_dark_ = true;
  uint32_t chrome_bg_color_ = 0xFF0C101C;
  uint32_t chrome_caption_color_ = 0xFF141B2D;
  uint32_t chrome_border_color_ = 0xFF23304A;
  uint32_t chrome_text_color_ = 0xFFF1F5F9;
  void ShowReminder();
  void ShowGuardPrompt();
  void HideGuardPrompt();
  void SetUpGuardPrompt();
  void SetUpGuardHost();
  void SetUpStandalonePrompt();
  void ShowGoldWidget();
  void HideGoldWidget();
  void SetUpGoldWidget();
  void SetUpGoldWidgetHost();
  void RunElevatedScript(const std::wstring& script, const std::wstring& arguments, bool wait,
                         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  bool SetTray(bool enabled);
  void RestoreMain();
  void SetUpWindowChrome();
  void ApplyWindowChromeTheme();
  void EmitWindowChromeState(bool force = false);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
