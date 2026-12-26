#include <flutter_window.h>

#include <csignal>
#include <iostream>
#include <memory>
#include <string>
#include <vector>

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

  // LG's kits from 11.4 on do this too, when appinfo.json says "disableBackHistoryAPI". The one for 11.2 does not know of it,
  // and then the TV keeps the Back button for itself and offers to end the app.
  std::unique_ptr<flutter::FlutterViewController> CreateController(
      const flutter::FlutterViewController::ViewProperties& properties,
      const flutter::DartProject& project,
      const std::vector<std::string>& switches) override {
    auto controller = FlutterWindow::CreateController(properties, project, switches);
    if (controller->view()) {
      controller->view()->SetWindowProperty("_WEBOS_ACCESS_POLICY_KEYS_BACK", "true");
    }
    return controller;
  }

  void OnDestroy() override {
    EndFilms();
    FlutterWindow::OnDestroy();
  }
};

}  // namespace

int main(int argc, char** argv) {
  StartDevelopmentLog();
  // Writing to somebody who has hung up is an error for whoever writes, and no reason to end the app. LG's kit for 11.2 leaves
  // that to us.
  std::signal(SIGPIPE, SIG_IGN);
  App app;
  return app.Run(argc, argv);
}
