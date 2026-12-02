# amc_app_guard_service.exe: App Guard's lock as a LocalSystem service.
#
# install_app_guard.ps1 copies it alone into Program Files (a folder a
# standard user cannot write, so the service binary cannot be swapped), so it
# links the C runtime statically rather than relying on the DLLs beside AMC.
# Directory-scoped: only targets in this folder are affected.
foreach(flags CMAKE_CXX_FLAGS_DEBUG CMAKE_CXX_FLAGS_PROFILE CMAKE_CXX_FLAGS_RELEASE)
  string(REPLACE "/MD" "/MT" ${flags} "${${flags}}")
endforeach()
# Argon2id at 64 MiB takes seconds unoptimised; a debug service would make
# every password check crawl.
string(REPLACE "/RTC1" "" CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_DEBUG}")
string(REPLACE "/Od" "/O2" CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_DEBUG}")
string(REPLACE "/Ob0" "/Ob2" CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_DEBUG}")

set(APP_GUARD_SHARED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../packages/amc_app_guard/windows")

add_executable(amc_app_guard_service
  "service_main.cpp"
  "guard_core.cpp"
  "guard_store.cpp"
  "pipe_server.cpp"
  "etw_process.cpp"
  "argon2.cpp"
  "phone_crypto.cpp"
  "json.cpp"
  "util.cpp"
  # The same watcher AMC runs in-process: matching, holds, relock, own tree.
  "${APP_GUARD_SHARED_DIR}/process_watcher.cpp"
)

set_target_properties(amc_app_guard_service PROPERTIES
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>"
)
target_compile_features(amc_app_guard_service PRIVATE cxx_std_17)
target_compile_options(amc_app_guard_service PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(amc_app_guard_service PRIVATE
  UNICODE
  _UNICODE
  NOMINMAX
)
target_include_directories(amc_app_guard_service PRIVATE "${APP_GUARD_SHARED_DIR}")
target_link_libraries(amc_app_guard_service PRIVATE
  advapi32.lib
  bcrypt.lib
  ole32.lib
  shell32.lib
  user32.lib
  userenv.lib
  version.lib
  wtsapi32.lib
)
