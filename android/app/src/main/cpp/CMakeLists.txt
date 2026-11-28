cmake_minimum_required(VERSION 3.22.1)
project(kira_restore LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

add_library(kira_restore SHARED
    kira_restore_engine.cpp
    kira_restore_api.cpp
)

target_include_directories(kira_restore PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(kira_restore PRIVATE ${CMAKE_DL_LIBS})
target_compile_options(kira_restore PRIVATE -Wall -Wextra -Wno-missing-field-initializers)

if(ANDROID)
    # Required for Android 15+ 16KB memory page size compatibility.
    target_link_options(kira_restore PRIVATE "-Wl,-z,max-page-size=16384")
else()
    option(KIRA_RESTORE_BUILD_TESTS "Build Linux host verification tools" OFF)
    if(KIRA_RESTORE_BUILD_TESTS)
        add_executable(kira_restore_cli kira_restore_cli.cpp)
        target_link_libraries(kira_restore_cli PRIVATE kira_restore)
    endif()
endif()

# Optional ncnn super-resolution library (libkira_ncnn_sr.so).
# Fetched via: python3 scripts/fetch_ncnn_sdk.py --platform android (or linux)
get_filename_component(KIRA_REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)

if(ANDROID)
    set(KIRA_NCNN_ROOT "${KIRA_REPO_ROOT}/third_party/ncnn/android/${ANDROID_ABI}")
else()
    set(KIRA_NCNN_ROOT "${KIRA_REPO_ROOT}/third_party/ncnn/linux")
endif()
set(KIRA_NCNN_DIR "${KIRA_NCNN_ROOT}/lib/cmake/ncnn")

if(EXISTS "${KIRA_NCNN_DIR}/ncnnConfig.cmake")
    set(ncnn_DIR "${KIRA_NCNN_DIR}")
    find_package(ncnn REQUIRED)

    add_library(kira_ncnn_sr SHARED
        kira_ncnn_sr.cpp
    )
    target_include_directories(kira_ncnn_sr
        PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}
        PRIVATE "${KIRA_NCNN_ROOT}/include"
    )
    target_link_libraries(kira_ncnn_sr PRIVATE ncnn)
    target_compile_options(kira_ncnn_sr PRIVATE
        -Wall -Wextra -Wno-missing-field-initializers
        -fvisibility=hidden
    )

    if(ANDROID)
        # Required for Android 15+ 16KB memory page size compatibility and smaller binary size.
        target_link_options(kira_ncnn_sr PRIVATE
            "-Wl,-z,max-page-size=16384"
            "-Wl,--gc-sections"
            "-Wl,--exclude-libs,ALL"
            "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/kira_ncnn_sr.map"
            "-Wl,--icf=safe"
        )
    endif()
else()
    message(WARNING "ncnn SDK not found at ${KIRA_NCNN_DIR}; skipping libkira_ncnn_sr.so (run scripts/fetch_ncnn_sdk.py)")
endif()
