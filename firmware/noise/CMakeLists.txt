# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
# BlueConnect firmware: peripheral_uart (NCS) chassis plus the BlueConnect
# GATT service (segment + link + app API), switchable via CONFIG_BLUECONNECT.
cmake_minimum_required(VERSION 3.20.0)

find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(blueconnect_firmware)

# The proto files are at the repo root, where every client reads them. nanopb
# requires each one and its .options side by side under the app tree.
foreach(proto link application)
  configure_file(${CMAKE_CURRENT_SOURCE_DIR}/../../proto/${proto}.proto
                 ${CMAKE_CURRENT_SOURCE_DIR}/src/${proto}.proto COPYONLY)
  configure_file(${CMAKE_CURRENT_SOURCE_DIR}/../../proto/${proto}.options
                 ${CMAKE_CURRENT_SOURCE_DIR}/src/${proto}.options COPYONLY)
endforeach()

if(CONFIG_BLUECONNECT)
  list(APPEND CMAKE_MODULE_PATH ${ZEPHYR_BASE}/modules/nanopb)
  include(nanopb)
  zephyr_nanopb_sources(app src/link.proto src/application.proto)
  # The BlueConnect service (GATT table, dispatcher, framing) and the
  # application commands come from
  # firmware/common; this app supplies the Noise link behind link_iface.h.
  target_include_directories(app PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../common/src)
  target_sources(app PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/gatt_service.c
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/application.c
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/segment.c
    ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/dfu.c
    src/link.c
    src/registration_ui.c)
  # dfu.c includes MCUmgr's img_mgmt.h, which includes MCUboot's image
  # header. This interface library supplies MCUboot's include directories.
  target_link_libraries(app PRIVATE MCUBOOT_BOOTUTIL)
endif()

# The peripheral_uart chassis is shared; src/main.c is the app-init shim.
target_sources(app PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/../common/src/app_main.c
  src/main.c)
