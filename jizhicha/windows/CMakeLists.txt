# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(jizhicha LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "jizhicha")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Bundle the embedded HUSE VPN native engine next to the Flutter executable.
# This is a DLL loaded by Dart FFI; no separate VPN window or process is used.
set(HUSE_VPN_SOURCE_DIR "${CMAKE_SOURCE_DIR}/../huse-vpn-next" CACHE PATH "HUSE VPN source directory")
set(HUSE_VPN_RELEASE_DLL "${HUSE_VPN_SOURCE_DIR}/target/release/huse_vpn_ffi.dll")
set(HUSE_VPN_FFI_DLL "${HUSE_VPN_RELEASE_DLL}")

# Never package an old native engine by accident. Every Flutter Windows build
# first asks Cargo to produce the exact release DLL copied beside the app.
find_program(CARGO_EXECUTABLE NAMES cargo)
if(NOT CARGO_EXECUTABLE)
  message(FATAL_ERROR "Rust cargo was not found; it is required to build the embedded VPN engine")
endif()
find_program(POWERSHELL_EXECUTABLE NAMES pwsh powershell)
if(NOT POWERSHELL_EXECUTABLE)
  message(FATAL_ERROR "PowerShell was not found; it is required to build the embedded VPN engine")
endif()
add_custom_target(huse_vpn_ffi_build
  COMMAND "${POWERSHELL_EXECUTABLE}" -NoProfile -NonInteractive
    -ExecutionPolicy Bypass -File "${CMAKE_CURRENT_SOURCE_DIR}/build_rust.ps1"
    -CargoExecutable "${CARGO_EXECUTABLE}"
    -ManifestPath "${HUSE_VPN_SOURCE_DIR}/Cargo.toml"
    -WorkspacePath "${HUSE_VPN_SOURCE_DIR}"
  WORKING_DIRECTORY "${HUSE_VPN_SOURCE_DIR}"
  BYPRODUCTS "${HUSE_VPN_RELEASE_DLL}"
  COMMENT "Building embedded HUSE VPN FFI engine with Cargo"
  VERBATIM
)

# Always use the signed amd64 DLL from the official Wintun 0.14.1 archive.
# Do not pick up stale copies from an unrelated Cargo build.
set(HUSE_WINTUN_DLL "${CMAKE_CURRENT_SOURCE_DIR}/wintun/wintun.dll")
file(SHA256 "${HUSE_WINTUN_DLL}" WINTUN_SHA256)
if(NOT WINTUN_SHA256 STREQUAL "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce")
  message(FATAL_ERROR "Expected the original Wintun 0.14.1 amd64 DLL")
endif()

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Cache the portable bundle location before any plugin downloads can fail.
# Otherwise a second configure keeps CMake's default under Program Files.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
# Use the plugin's versioned x64 runtime, even when a system SDK is installed.
set(USE_SYSTEM_ONNXRUNTIME OFF CACHE BOOL "Bundle ONNX Runtime")
include(flutter/generated_plugins.cmake)

# Some third-party Windows plugins contain UTF-8 comments. The runner uses
# /WX, so MSVC's default system code page (936 on Chinese Windows) would turn
# warning C4819 into a hard build failure and silently leave the plugin out of
# the packaged application. Apply the same source encoding to every plugin
# target after generated_plugins.cmake has created them.
if(MSVC)
  foreach(plugin ${FLUTTER_PLUGIN_LIST})
    if(TARGET ${plugin}_plugin)
      target_compile_options(${plugin}_plugin PRIVATE /utf-8)
    endif()
  endforeach()
endif()


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

# Ship the release CRT beside the executable for machines without Visual Studio.
if(MSVC)
  set(CMAKE_INSTALL_SYSTEM_RUNTIME_DESTINATION "${INSTALL_BUNDLE_LIB_DIR}")
  set(CMAKE_INSTALL_SYSTEM_RUNTIME_COMPONENT Runtime)
  include(InstallRequiredSystemLibraries)
endif()

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

# 打包内置 HUSE VPN 客户端（用于一键建立校园网 VPN 隧道），放到可执行文件同目录。
# install 规则用于正式打包；调试期（flutter run）的同步拷贝放在 runner/CMakeLists.txt
# 的 POST_BUILD 里，因为 jizhicha 这个 target 是在那里定义的。
if(HUSE_VPN_FFI_DLL)
  install(FILES "${HUSE_VPN_FFI_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    RENAME "huse_vpn_ffi.dll" COMPONENT Runtime)
endif()

# 打包 wintun.dll（HUSE VPN 依赖的 Windows TUN 驱动包装，必须与客户端同目录）。
install(FILES "${HUSE_WINTUN_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  RENAME "wintun.dll" COMPONENT Runtime)

# Keep the notices for the bundled native libraries with the distribution.
set(ONNX_DIST "${flutter_onnxruntime_BINARY_DIR}/onnxruntime/onnxruntime-win-x64-${ONNXRUNTIME_VERSION}")
install(FILES "${ONNX_DIST}/LICENSE" "${ONNX_DIST}/ThirdPartyNotices.txt"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/onnxruntime" COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/wintun/LICENSE.txt"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/wintun" COMPONENT Runtime)
install(FILES "${HUSE_VPN_SOURCE_DIR}/vendor/wintun-bindings-0.6.4/LICENSE"
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}/licenses/wintun-bindings" COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
