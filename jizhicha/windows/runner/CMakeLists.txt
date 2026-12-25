cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "teaching_webview.cpp"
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

# The runner contains Chinese fallback messages returned to Flutter. Tell MSVC
# to interpret source files as UTF-8 instead of the machine code page (936).
if(MSVC)
  target_compile_options(${BINARY_NAME} PRIVATE /utf-8)
endif()

# 让 MSBuild 自动生成带 UAC 的 manifest（requireAdministrator），
# 而不是在 runner.exe.manifest 里写 trustInfo（会和 Flutter 自动生成的 manifest 合并时 mt.exe 报错 LNK1327）。
# 启动 jizhicha.exe 时自动 UAC 提权，整个进程树都是管理员，
# 这样内置 HUSE VPN 加载 Wintun / 改路由表才不会报 ERROR_ELEVATION_REQUIRED。
set_target_properties(${BINARY_NAME} PROPERTIES
  VS_GLOBAL_UACExecutionLevel "requireAdministrator"
)

# Flutter uses the Ninja generator on Windows, so the Visual Studio property
# above is not enough there. Embed the UAC level through the MSVC linker too.
if(MSVC)
  target_link_options(${BINARY_NAME} PRIVATE "/MANIFESTUAC:level='requireAdministrator'")
endif()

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

# Use pinned NuGet archives without requiring nuget.exe on PATH. Cache in
# the build tree; never fetch libraries or scripts at application startup.
function(teaching_package package version digest)
  set(dir "${CMAKE_CURRENT_BINARY_DIR}/${package}-${version}")
  set(archive "${dir}.zip")
  file(DOWNLOAD
    "https://api.nuget.org/v3-flatcontainer/${package}/${version}/${package}.${version}.nupkg"
    "${archive}" EXPECTED_HASH "SHA256=${digest}" TLS_VERIFY ON TIMEOUT 120)
  if(NOT EXISTS "${dir}/.extracted")
    file(MAKE_DIRECTORY "${dir}")
    execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${archive}"
      WORKING_DIRECTORY "${dir}" RESULT_VARIABLE error)
    if(error)
      message(FATAL_ERROR "Unable to unpack ${package}")
    endif()
    file(TOUCH "${dir}/.extracted")
  endif()
  target_include_directories(${BINARY_NAME} SYSTEM PRIVATE "${dir}/build/native/include")
  if(package STREQUAL "microsoft.web.webview2")
    target_link_libraries(${BINARY_NAME} PRIVATE
      "${dir}/build/native/x64/WebView2LoaderStatic.lib" version shlwapi ole32)
    install(FILES "${dir}/LICENSE.txt" "${dir}/NOTICE.txt"
      DESTINATION "$<TARGET_FILE_DIR:${BINARY_NAME}>/licenses/webview2" COMPONENT Runtime)
  endif()
endfunction()
teaching_package(microsoft.web.webview2 1.0.3650.58
  911A472128C82AC8BAA0C486C23342CC9DD6E7DC50D754E676726642CA065C60)
teaching_package(nlohmann.json 3.11.3
  70DB5F6ADCE6852393468C7CFB540A9232A57F3AA12757F11E29F0767F9EBA68)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/nlohmann-LICENSE.txt"
  DESTINATION "$<TARGET_FILE_DIR:${BINARY_NAME}>/licenses" COMPONENT Runtime)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
add_dependencies(${BINARY_NAME} huse_vpn_ffi_build)

# 调试期（flutter run）不会执行 install，这里用 POST_BUILD 把内置 HUSE VPN 与 wintun.dll
# 同步拷贝到 build 输出目录（与 exe 同目录），方便直接调试 VPN 一键连接功能。
# 正式打包的拷贝由顶层 CMakeLists 的 install 规则负责。
if(HUSE_VPN_FFI_DLL)
  add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${HUSE_VPN_FFI_DLL}" "$<TARGET_FILE_DIR:${BINARY_NAME}>/huse_vpn_ffi.dll"
    COMMENT "Copying embedded HUSE VPN FFI engine")
endif()

if(EXISTS "${HUSE_WINTUN_DLL}")
  add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${HUSE_WINTUN_DLL}" "$<TARGET_FILE_DIR:${BINARY_NAME}>/wintun.dll"
    COMMENT "Copying bundled wintun.dll next to the executable")
endif()
