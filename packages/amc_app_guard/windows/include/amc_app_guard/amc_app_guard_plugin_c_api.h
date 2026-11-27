#ifndef AMC_APP_GUARD_PLUGIN_C_API_H_
#define AMC_APP_GUARD_PLUGIN_C_API_H_
#include <flutter_plugin_registrar.h>
#ifdef FLUTTER_PLUGIN_IMPL
#define AMC_APP_GUARD_EXPORT __declspec(dllexport)
#else
#define AMC_APP_GUARD_EXPORT __declspec(dllimport)
#endif
extern "C" AMC_APP_GUARD_EXPORT void AmcAppGuardPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);
#endif
