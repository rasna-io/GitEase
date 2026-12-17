cmake_minimum_required(VERSION 3.16)

project(GitEase VERSION 1.0.0 LANGUAGES CXX)

# project(VERSION) accepts only numbers, so the pre-release label lives here.
# Leave it empty for a final release.
set(PROJECT_VERSION_SUFFIX "alpha")

set(PROJECT_VERSION_SHORT ${CMAKE_PROJECT_VERSION_MAJOR}.${CMAKE_PROJECT_VERSION_MINOR}.${CMAKE_PROJECT_VERSION_PATCH})
if(PROJECT_VERSION_SUFFIX)
    set(PROJECT_VERSION_FULL "${PROJECT_VERSION_SHORT}-${PROJECT_VERSION_SUFFIX}")
else()
    set(PROJECT_VERSION_FULL "${PROJECT_VERSION_SHORT}")
endif()

set(CMAKE_AUTOMOC ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_INCLUDE_CURRENT_DIR ON)


set(MAIN_TARGET_NAME ${CMAKE_PROJECT_NAME})
set(MAIN_TARGET_URI ${MAIN_TARGET_NAME})

set(THIRD_PARTY_DIR "${CMAKE_SOURCE_DIR}/Ext" CACHE PATH "Path to third-party libraries")

include(libgit.cmake)
include(libarchive.cmake)

# Flatten generation of all sub-dependent libraries
set(QT_QML_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/Qml)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Quick Gui Concurrent Svg Network)

# Needs Qt Core and Network, so it comes after find_package (unlike the prebuilt libraries above).
include(kdsingleapplication.cmake)

# Dependencies
add_subdirectory(Res/)
add_subdirectory(Qml/Style/)

# Extra QML File properties
set_source_files_properties(
    Qml/Core/Models/Enums.qml
    Qml/Core/Services/GitService.qml
    Qml/View/Components/Rebase/RebaseActions.qml

    PROPERTIES
        QT_QML_SINGLETON_TYPE True
)


# Executable Definition
if (WIN32)
    qt_add_executable(${MAIN_TARGET_NAME}
        WIN32
        Src/main.cpp
    )

    # Embed .ico into the executable so Windows shortcuts use the app icon.
    set(WINDOWS_APP_ICON_RC "${CMAKE_SOURCE_DIR}/Res/Images/Logo.rc")
    set(WINDOWS_APP_ICON_ICO "${CMAKE_SOURCE_DIR}/Res/Images/Logo.ico")
    if (EXISTS "${WINDOWS_APP_ICON_RC}" AND EXISTS "${WINDOWS_APP_ICON_ICO}")
        target_sources(${MAIN_TARGET_NAME} PRIVATE "${WINDOWS_APP_ICON_RC}")
    endif()
else()
    qt_add_executable(${MAIN_TARGET_NAME}
        Src/main.cpp
    )
endif()


target_link_libraries(GitEase PRIVATE Qt6::Core)
target_include_directories(${MAIN_TARGET_NAME} PRIVATE ${INCLUDE_DIRS_BACKEND})
target_compile_definitions(${MAIN_TARGET_NAME} PRIVATE GITEASE_VERSION="${PROJECT_VERSION_FULL}")

# NO_CACHEGEN is set for qt_add_qml_module() in DEBUG mode so we can have a better QML Preview
# functionality (Only Qt6.6 and later)
if (CMAKE_BUILD_TYPE STREQUAL "Debug")
    set(MODULE_CACHEGEN_STATE
        NO_CACHEGEN
    )
endif()



include(backend.cmake)
include(Resources.cmake)

# Project Files
qt_add_qml_module(${MAIN_TARGET_NAME}
    URI ${MAIN_TARGET_URI}
    VERSION 1.0
    ${MODULE_CACHEGEN_STATE}
    QML_FILES
        Qml/Main.qml
        ${RESOURCES_CORE}
        ${RESOURCES_UICORE}
        ${RESOURCES_COMPONENTS}
        ${RESOURCES_POPUPS}
        ${RESOURCES_PAGES}
        ${RESOURCES_VIEW}
        ${RESOURCES_SERVICES}

    SOURCES
        ${HEADERS_BACKEND}
        ${SOURCES_BACKEND}
)

target_link_libraries(${MAIN_TARGET_NAME} PRIVATE
    Qt6::Quick
    Qt6::Gui
    Qt6::Concurrent
    Qt6::Svg
    Qt6::Network
    kdsingleapplication
    libarchive
    ${MAIN_TARGET_NAME}_Styleplugin
    ${MAIN_TARGET_NAME}_Style_Implplugin
    ${MAIN_TARGET_NAME}.Resourcesplugin
    libgit2
)


include(GNUInstallDirs)
install(TARGETS ${MAIN_TARGET_NAME}
    BUNDLE DESTINATION .
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)

if (WIN32)
    target_link_libraries(${MAIN_TARGET_NAME} PRIVATE dwmapi shell32 ole32)

    # Copy archive.dll next to the executable after every build
    add_custom_command(TARGET ${MAIN_TARGET_NAME} POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${LIBARCHIVE_DLL}"
            "$<TARGET_FILE_DIR:${MAIN_TARGET_NAME}>/archive.dll"
        COMMENT "Copying archive.dll to output directory"
    )
endif()

# Make Qt Creator aware of where the QML modules live
set(QML_IMPORT_PATH ${QT_QML_OUTPUT_DIRECTORY} CACHE STRING "QtCreator QML Modules Lookup")

include(CTest)
if (BUILD_TESTING)
    add_subdirectory(tests)
endif()

if(UNIX AND NOT APPLE)
    set_target_properties(GitEase PROPERTIES
        INSTALL_RPATH "\$ORIGIN/../lib"
        BUILD_WITH_INSTALL_RPATH FALSE
    )

    target_link_options(GitEase PRIVATE "LINKER:--as-needed")
    find_package(Qt6 QUIET COMPONENTS ShaderTools)
    if(TARGET Qt6::ShaderTools)
        get_target_property(_shadertools_file Qt6::ShaderTools IMPORTED_LOCATION_RELEASE)
        get_target_property(_shadertools_soname Qt6::ShaderTools IMPORTED_SONAME_RELEASE)
        install(FILES "${_shadertools_file}" DESTINATION lib RENAME "${_shadertools_soname}")
    else()
        message(WARNING "Qt6ShaderTools not found; Qt5Compat.GraphicalEffects will not load from the .deb")
    endif()

    option(GITEASE_BUNDLE_XCB_LIBS "Bundle the xcb helper libraries into the package" ON)
    if(GITEASE_BUNDLE_XCB_LIBS)
        set(_gitease_bundled_sonames
            libxcb-cursor.so.0
            libxcb-icccm.so.4
            libxcb-image.so.0
            libxcb-keysyms.so.1
            libxcb-render-util.so.0
            libxcb-util.so.1
            libxcb-xinerama.so.0
            libxcb-xkb.so.1
        )
        foreach(_soname IN LISTS _gitease_bundled_sonames)
            string(MAKE_C_IDENTIFIER "GITEASE_BUNDLE_${_soname}" _var)
            find_file(${_var} NAMES ${_soname}
                PATHS /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib
                NO_DEFAULT_PATH)
            if(${_var})
                get_filename_component(_real "${${_var}}" REALPATH)
                install(FILES "${_real}" DESTINATION lib RENAME ${_soname})
            else()
                message(WARNING "${_soname} not found; the .deb will need it installed on the system")
            endif()
        endforeach()
    endif()

    install(TARGETS ${MAIN_TARGET_NAME} RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

    # install(PROGRAMS gitease-launcher.sh DESTINATION ${CMAKE_INSTALL_BINDIR})

    qt_generate_deploy_qml_app_script(
        TARGET GitEase
        OUTPUT_SCRIPT deploy_script
        NO_UNSUPPORTED_PLATFORM_ERROR
    )
    install(SCRIPT ${deploy_script})

    install(FILES gitease.desktop DESTINATION share/applications)

    install(FILES Res/Images/LogoSVG.svg DESTINATION share/icons/hicolor/scalable/apps RENAME gitease.svg)
endif()

include(packaging.cmake)
