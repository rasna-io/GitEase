# ========== EMBEDDED KDSINGLEAPPLICATION SETUP ==========

set(KDSINGLEAPPLICATION_ROOT "${THIRD_PARTY_DIR}/kdsingleapplication")

if (WIN32)
    set(KDSINGLEAPPLICATION_PLATFORM "Windows")
elseif (APPLE)
    set(KDSINGLEAPPLICATION_PLATFORM "Darwin")
else()
    set(KDSINGLEAPPLICATION_PLATFORM "Linux")
endif()

set(KDSINGLEAPPLICATION_LIBRARY
    "${KDSINGLEAPPLICATION_ROOT}/lib/${KDSINGLEAPPLICATION_PLATFORM}/libkdsingleapplication-qt6.a")

if (NOT EXISTS "${KDSINGLEAPPLICATION_LIBRARY}")
    message(FATAL_ERROR
        "KDSingleApplication has not been built for ${KDSINGLEAPPLICATION_PLATFORM} yet: "
        "${KDSINGLEAPPLICATION_LIBRARY} is missing. See the notes at the top of "
        "kdsingleapplication.cmake (Linux: Scripts/rebuild_ext.sh).")
endif()

add_library(kdsingleapplication STATIC IMPORTED GLOBAL)
set_target_properties(kdsingleapplication PROPERTIES
    IMPORTED_LOCATION             "${KDSINGLEAPPLICATION_LIBRARY}"
    INTERFACE_INCLUDE_DIRECTORIES "${KDSINGLEAPPLICATION_ROOT}/include"
    # Without this the header would ask for DLL-imported symbols.
    INTERFACE_COMPILE_DEFINITIONS "KDSINGLEAPPLICATION_STATIC_BUILD"
)

# The same dependencies KDSingleApplication's own CMake export declares.
target_link_libraries(kdsingleapplication INTERFACE Qt6::Core Qt6::Network)
if (WIN32)
    target_link_libraries(kdsingleapplication INTERFACE kernel32)
endif()

message(STATUS "KDSingleApplication path: ${KDSINGLEAPPLICATION_LIBRARY}")