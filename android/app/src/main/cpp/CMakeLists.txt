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
    option(KIRA_RESTORE_BUILD_TESTS "Build Linux host verification tool" OFF)
    if(KIRA_RESTORE_BUILD_TESTS)
        add_executable(kira_restore_cli kira_restore_cli.cpp)
        target_link_libraries(kira_restore_cli PRIVATE kira_restore)
    endif()
endif()
