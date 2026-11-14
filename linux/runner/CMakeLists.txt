cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

find_program(CARGO_EXECUTABLE cargo REQUIRED)
find_program(FRB_CODEGEN_EXECUTABLE flutter_rust_bridge_codegen)

set(FRB_CODEGEN_INPUTS
  "${CMAKE_SOURCE_DIR}/../native/alice_platform/src/api.rs"
  "${CMAKE_SOURCE_DIR}/../native/alice_platform/src/state.rs"
  "${CMAKE_SOURCE_DIR}/../native/alice_platform/src/config.rs"
  "${CMAKE_SOURCE_DIR}/../flutter_rust_bridge.yaml"
)
set(FRB_GENERATED_DART
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/api.dart"
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/config.dart"
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/frb_generated.dart"
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/frb_generated.io.dart"
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/frb_generated.web.dart"
  "${CMAKE_SOURCE_DIR}/../lib/rust_gen/state.dart"
)
set(FRB_GENERATED_RUST
  "${CMAKE_SOURCE_DIR}/../native/alice_platform/src/frb_generated.rs"
  "${CMAKE_SOURCE_DIR}/../linux/runner/frb_generated.h"
)

if(FRB_CODEGEN_EXECUTABLE AND NOT EXISTS "${CMAKE_SOURCE_DIR}/../lib/rust_gen/frb_generated.dart")
  add_custom_command(
    OUTPUT ${FRB_GENERATED_DART} ${FRB_GENERATED_RUST}
    COMMAND ${FRB_CODEGEN_EXECUTABLE} generate
    WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}/.."
    DEPENDS ${FRB_CODEGEN_INPUTS}
    COMMENT "Running flutter_rust_bridge codegen"
    VERBATIM
  )
  add_custom_target(frb_codegen ALL
    DEPENDS ${FRB_GENERATED_DART} ${FRB_GENERATED_RUST}
  )
else()
  message(STATUS "FRB codegen: using pre-generated files")
  add_custom_target(frb_codegen ALL)
endif()

set(ALICE_NATIVE_DIR "${CMAKE_SOURCE_DIR}/../native")
set(ALICE_TARGET_DIR "${ALICE_NATIVE_DIR}/target/$<IF:$<CONFIG:Debug>,debug,release>")
set(ALICE_PLATFORM_LIB "${ALICE_TARGET_DIR}/libalice_platform.a")
set(ALICE_LAYER_SHELL_LIB "${ALICE_TARGET_DIR}/libalice_layer_shell.a")

set(ALICE_CARGO_BUILD_ARGS build --manifest-path "${ALICE_NATIVE_DIR}/Cargo.toml")
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  list(APPEND ALICE_CARGO_BUILD_ARGS --release)
endif()

file(GLOB_RECURSE ALICE_RUST_SOURCES CONFIGURE_DEPENDS
  "${ALICE_NATIVE_DIR}/alice_platform/src/*.rs"
  "${ALICE_NATIVE_DIR}/alice_layer_shell/src/*.rs"
)

set(ALICE_RUST_INPUTS
  ${ALICE_RUST_SOURCES}
  "${ALICE_NATIVE_DIR}/Cargo.toml"
  "${ALICE_NATIVE_DIR}/Cargo.lock"
  "${ALICE_NATIVE_DIR}/alice_platform/Cargo.toml"
  "${ALICE_NATIVE_DIR}/alice_layer_shell/Cargo.toml"
  "${CMAKE_SOURCE_DIR}/../flutter_rust_bridge.yaml"
)

add_custom_command(
  OUTPUT "${ALICE_PLATFORM_LIB}" "${ALICE_LAYER_SHELL_LIB}"
  COMMAND ${CARGO_EXECUTABLE} ${ALICE_CARGO_BUILD_ARGS} --package alice_platform --package alice_layer_shell
  DEPENDS ${ALICE_RUST_INPUTS}
  WORKING_DIRECTORY "${ALICE_NATIVE_DIR}"
  COMMENT "Building Alice Rust native libraries"
  VERBATIM
)

add_custom_target(alice_rust_native ALL DEPENDS "${ALICE_PLATFORM_LIB}" "${ALICE_LAYER_SHELL_LIB}")
add_dependencies(alice_rust_native frb_codegen)

add_executable(${BINARY_NAME}
  "main.cc"
  "alice_application.cc"
  "alice_topology.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

apply_standard_settings(${BINARY_NAME})
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

add_dependencies(${BINARY_NAME} alice_rust_native)

target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK_LAYER_SHELL)
# bluer's libdbus transport is statically included in alice_platform.
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::DBUS)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::ALSA)
target_link_libraries(${BINARY_NAME} PRIVATE "${ALICE_PLATFORM_LIB}")
target_link_libraries(${BINARY_NAME} PRIVATE "${ALICE_LAYER_SHELL_LIB}")

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Export statically-linked Rust symbols to the dynamic symbol table so that
# DynamicLibrary.process() / dlsym() can find flutter_rust_bridge entry points.
target_link_options(${BINARY_NAME} PRIVATE -Wl,--export-dynamic)

# Pure topology model regression tests. Flutter builds do not enable these by
# default; see openspec/changes/decouple-engine-output-lifecycle/evidence for
# the verification commands.
option(ALICE_BUILD_TESTS "Build Alice runner unit tests" OFF)
if(ALICE_BUILD_TESTS)
  add_executable(alice_topology_test
    "tests/alice_topology_test.cc"
    "alice_topology.cc"
  )
  apply_standard_settings(alice_topology_test)
  set_target_properties(alice_topology_test PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run")
  add_test(NAME alice_topology_test COMMAND alice_topology_test)
endif()
