#ifndef AMC_APP_GUARD_SERVICE_CLIENT_H_
#define AMC_APP_GUARD_SERVICE_CLIENT_H_

#include <windows.h>

#include <string>

namespace amc_guard {

struct ServiceReply {
  // False when no trusted server answered; |error| says why.
  bool connected = false;
  std::string reply;
  std::string error;
};

// Sends one JSON request to the App Guard service pipe and waits for the
// reply. With |strict| the server must be the process the service control
// manager runs as AmcAppGuard, so a program that grabbed the pipe name while
// the service was stopped never sees a password; without it (the console
// service used for testing) it may run in this session.
ServiceReply ServiceRequest(const std::wstring& pipe_name, bool strict,
                            const std::string& request, DWORD timeout_ms);

struct ServiceState {
  bool installed = false;
  bool running = false;
};

// Asks the service control manager about the AmcAppGuard service.
ServiceState QueryServiceState();

}  // namespace amc_guard

#endif  // AMC_APP_GUARD_SERVICE_CLIENT_H_
