# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
# Verdigris firmware: peripheral_uart (NCS) chassis plus the Verdigris
# GATT service (segment + link + app API), switchable via CONFIG_VERDIGRIS.
cmake_minimum_required(VERSION 3.20.0)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(verdigris_firmware)

# The proto is at the repo root (single source of truth with the C# side);
# nanopb requires it and its .options side by side under the app tree.
configure_file(${CMAKE_CURRENT_SOURCE_DIR}/../../proto/verdigris.proto
               ${CMAKE_CURRENT_SOURCE_DIR}/src/verdigris.proto COPYONLY)
configure_file(${CMAKE_CURRENT_SOURCE_DIR}/../../proto/verdigris.options
               ${CMAKE_CURRENT_SOURCE_DIR}/src/verdigris.options COPYONLY)

if(CONFIG_VERDIGRIS)
  list(APPEND CMAKE_MODULE_PATH ${ZEPHYR_BASE}/modules/nanopb)
  include(nanopb)
  zephyr_nanopb_sources(app src/verdigris.proto)
  # The Verdigris service (GATT table, dispatcher, framing) comes from
  # firmware/common; this app supplies the Noise link behind link_iface.h.
  target_include_directories(app PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../common/src)
  target_sources(app PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/verdigris.c
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/segment.c
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/dfu.c
    src/link.c
    src/pairing_ui.c)
  # dfu.c includes MCUmgr's img_mgmt.h, which includes MCUboot's image
  # header. This interface library supplies MCUboot's include directories.
  target_link_libraries(app PRIVATE MCUBOOT_BOOTUTIL)
endif()

# The peripheral_uart chassis is shared; src/main.c is the app-init shim.
target_sources(app PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/app_main.c
  src/main.c)
