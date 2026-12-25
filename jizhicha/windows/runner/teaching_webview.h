#pragma once

#include <windows.h>
#include <flutter/binary_messenger.h>
#include <memory>

class TeachingWebView {
 public:
  TeachingWebView(flutter::BinaryMessenger* messenger, HWND parent);
  ~TeachingWebView();

 private:
  struct Bridge;
  std::unique_ptr<Bridge> bridge_;
};
