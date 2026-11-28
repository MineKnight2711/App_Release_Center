cmake_minimum_required(VERSION 3.14)
project(amc_app_guard LANGUAGES CXX)
set(PLUGIN_NAME "amc_app_guard_plugin")
add_library(${PLUGIN_NAME} SHARED
  "amc_app_guard_plugin.cpp"
  "process_watcher.cpp"
  "service_client.cpp"
  "app_catalog.cpp"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL NOMINMAX UNICODE _UNICODE)
target_compile_options(${PLUGIN_NAME} PRIVATE /utf-8)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter flutter_wrapper_plugin
  user32.lib shell32.lib ole32.lib version.lib windowscodecs.lib dwmapi.lib wtsapi32.lib advapi32.lib
)
set(amc_app_guard_bundled_libraries "" PARENT_SCOPE)
