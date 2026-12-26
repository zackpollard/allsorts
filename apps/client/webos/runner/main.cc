#include <flutter_window.h>

#include <iostream>

#include "development_log.h"
#include "films.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

class App : public FlutterWindow {
 public:
  bool OnCreate() override {
    if (!FlutterWindow::OnCreate()) {
      std::cerr << "The app got no window" << std::endl;
      return false;
    }

    RegisterPlugins(GetRegistrar());
    return true;
  }

  void OnDestroy() override {
    EndFilms();
    FlutterWindow::OnDestroy();
  }
};

}  // namespace

int main(int argc, char** argv) {
  StartDevelopmentLog();
  App app;
  return app.Run(argc, argv);
}
