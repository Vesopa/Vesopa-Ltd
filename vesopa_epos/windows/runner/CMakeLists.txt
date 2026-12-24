cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "hardware.cpp"
  "store_update.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Settings > Network and hardware (hardware.cpp): adapters, Wi-Fi, devices.
target_link_libraries(${BINARY_NAME} PRIVATE "iphlpapi.lib" "ws2_32.lib" "wlanapi.lib"
  "setupapi.lib" "cfgmgr32.lib")

# Windows' own libraries BEFORE windowsapp.lib (2026-12-09, Nicky: "The
# program can't start because api-ms-win-core-console-l1-2-0.dll is missing"
# on Windows 10 IoT Enterprise 2016, build 14393). windowsapp.lib carries
# kernel32's functions too, routed through API sets; linked first it took them
# all, and AttachConsole came from console-l1-2-0, which 14393 does not have.
# With these first, only the WinRT calls go through windowsapp.lib (winrt-l1-1-0
# and winrt-error-l1-1-1, in every Windows 10). tool/check_till_imports.py,
# run by the release build, fails if an API set comes back.
target_link_libraries(${BINARY_NAME} PRIVATE "kernel32.lib" "user32.lib" "advapi32.lib"
  "ole32.lib" "oleaut32.lib" "shell32.lib" "shcore.lib")

# C++/WinRT, for updating a Store copy in place (store_update.cpp). C++20,
# because under C++17 its headers reach for <experimental/coroutine>, which the
# current MSVC refuses outright. Last: see above.
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib")
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_20)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
