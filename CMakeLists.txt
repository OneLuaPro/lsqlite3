# MIT License
#
# Copyright (c) 2026 The OneLuaPro project authors
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

cmake_minimum_required(VERSION 3.31)
project(lsqlite3 VERSION 0.9.7 LANGUAGES C)

# ------------------------------------------------------------------------------
# Other settings
set(CMAKE_C_STANDARD 99)
set(CMAKE_VERBOSE_MAKEFILE ON)

# ------------------------------------------------------------------------------
# Dependencies: Lua & SQLean
# find liblua installation and version info
if(NOT LUA_HINTS)
  if(WIN32)
    set(LUA_HINTS "c:/Apps")
  endif()
endif()
find_package(liblua REQUIRED CONFIG HINTS ${LUA_HINTS})
if(liblua_FOUND)
  message(STATUS "liblua version        : ${liblua_VERSION}")
  message(STATUS "liblua install prefix : ${LIBLUA_INSTALLDIR}")
  message(STATUS "liblua include dir    : ${LIBLUA_INCLUDEDIR}")
  message(STATUS "liblua lib dir        : ${LIBLUA_LIBDIR}")
else()
  message(FATAL_ERROR "Unable to find liblua version ${liblua_VERSION}.")
endif()
# Path to custom SQLean installation from previous steps
set(SQLEAN_DIR ${LUA_HINTS} CACHE PATH "Path to sqlean installation")

# ------------------------------------------------------------------------------
# Setup GNU-alike installatin directories
include (GNUInstallDirs)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${PROJECT_BINARY_DIR}/${CMAKE_INSTALL_LIBDIR})
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${PROJECT_BINARY_DIR}/${CMAKE_INSTALL_LIBDIR})
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${PROJECT_BINARY_DIR}/${CMAKE_INSTALL_BINDIR})
set(INSTALL_LIBDIR
  ${CMAKE_INSTALL_LIBDIR} CACHE PATH "Installation directory for libraries")
set(INSTALL_BINDIR
  ${CMAKE_INSTALL_BINDIR} CACHE PATH "Installation directory for executables")
set(INSTALL_INCLUDEDIR
  ${CMAKE_INSTALL_INCLUDEDIR} CACHE PATH "Installation directory for header files")
set(INSTALL_DOCDIR
  ${CMAKE_INSTALL_DOCDIR} CACHE PATH "Installation directory for documentation")
set(INSTALL_MANDIR
  ${CMAKE_INSTALL_MANDIR} CACHE PATH "Installation directory for manpages")
set(INSTALL_DATAROOTDIR
  ${CMAKE_INSTALL_DATAROOTDIR} CACHE PATH "Installation directory for data")
# Lua-specific installation dirs
set(INSTALL_TOP_CDIR
  ${INSTALL_LIBDIR}/lua/${liblua_VERSION_MAJOR}.${liblua_VERSION_MINOR})
set(INSTALL_TOP_LDIR
  ${INSTALL_DATAROOTDIR}/lua/${liblua_VERSION_MAJOR}.${liblua_VERSION_MINOR})

# ------------------------------------------------------------------------------
# Fetch external Source: lsqlite3
include(FetchContent)
set(FETCHCONTENT_QUIET ON)
message(STATUS "Fetching lsqlite3 source from lua.sqlite.org...")
set(ZIP_VERSION "v${PROJECT_VERSION_MAJOR}${PROJECT_VERSION_MINOR}${PROJECT_VERSION_PATCH}")
FetchContent_Declare(
  lsqlite3_source
  URL "https://lua.sqlite.org/home/zip/lsqlite3_${ZIP_VERSION}.zip"
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(lsqlite3_source)
FetchContent_GetProperties(lsqlite3_source SOURCE_DIR LSQLITE3_DIR)

# ------------------------------------------------------------------------------
# Corrections for lsqlite3.c and its documentation, see README.md. They are
# applied in this order to fresh copies, so changing them needs no new download.
# The copy also keeps the compiler away from the older sqlite3.h next to the
# downloaded lsqlite3.c.
find_package(Git REQUIRED)
set(PATCHED_DIR "${PROJECT_BINARY_DIR}/patched")
file(MAKE_DIRECTORY "${PATCHED_DIR}")
file(COPY_FILE "${LSQLITE3_DIR}/lsqlite3.c" "${PATCHED_DIR}/lsqlite3.c")
file(COPY_FILE "${LSQLITE3_DIR}/doc/lsqlite3.wiki" "${PATCHED_DIR}/lsqlite3.wiki")

function(apply_patch PATCH_NAME FILE_NAME)
  message(STATUS "Applying ${PATCH_NAME} ...")
  # LF, even if git has checked out the patch with CRLF
  configure_file("src/patches/${PATCH_NAME}" "${PATCHED_DIR}/${PATCH_NAME}"
    @ONLY NEWLINE_STYLE LF)
  file(SHA256 "${PATCHED_DIR}/${FILE_NAME}" HASH_BEFORE)
  execute_process(
    COMMAND "${GIT_EXECUTABLE}" apply --whitespace=nowarn "${PATCH_NAME}"
    WORKING_DIRECTORY "${PATCHED_DIR}"
    RESULT_VARIABLE PATCH_RESULT
  )
  # git skips files outside of the current directory without an error
  file(SHA256 "${PATCHED_DIR}/${FILE_NAME}" HASH_AFTER)
  if(NOT PATCH_RESULT EQUAL 0 OR HASH_BEFORE STREQUAL HASH_AFTER)
    message(FATAL_ERROR
      "${PATCH_NAME} does not apply to ${FILE_NAME} ${PROJECT_VERSION}.")
  endif()
endfunction()

apply_patch(01-crashes.patch lsqlite3.c)
apply_patch(02-results.patch lsqlite3.c)
apply_patch(03-documentation.patch lsqlite3.wiki)

# ------------------------------------------------------------------------------
# The Library Target
# Build the DLL using our custom loader and the patched lsqlite3.c
add_library(lsqlite3 SHARED 
  src/sqlean_loader.c 
  "${PATCHED_DIR}/lsqlite3.c"
)

# ------------------------------------------------------------------------------
# Include Directories
target_include_directories(lsqlite3 BEFORE PRIVATE
  src
  "${LIBLUA_INCLUDEDIR}" 
  "${SQLEAN_DIR}/include"
)

# ------------------------------------------------------------------------------
# Compiler Definitions & Mapping
target_compile_definitions(lsqlite3 PRIVATE 
  LUA_BUILD_AS_DLL
  LUA_LIB
  _CRT_SECURE_NO_WARNINGS
  SQLITE_CORE
  LSQLITE_VERSION="${PROJECT_VERSION}"
)
set_source_files_properties("${PATCHED_DIR}/lsqlite3.c" PROPERTIES 
  COMPILE_DEFINITIONS "luaopen_lsqlite3=luaopen_lsqlite3_original"
)
if(MSVC)
  # Mutes warning C4005: "LUA_LIB": Macro-Redefinition in lsqlite3.c
  # as LUA_LIB is defined in lsqlite3.c for historical reasons
  set_source_files_properties("${PATCHED_DIR}/lsqlite3.c" PROPERTIES 
    COMPILE_FLAGS "/wd4005"
)
endif()
  
# ------------------------------------------------------------------------------
# Link against the static sqlean.lib (which includes SQLite) and Lua
target_link_libraries(lsqlite3 PRIVATE 
  "${SQLEAN_DIR}/lib/sqlean.lib"
  "${LIBLUA_LIBDIR}/liblua.lib"
)

# ------------------------------------------------------------------------------
# Output Configuration
# Ensure the output is named lsqlite3.dll without "lib" prefix
set_target_properties(lsqlite3 PROPERTIES 
  PREFIX "" 
  OUTPUT_NAME "lsqlite3"
)

# ------------------------------------------------------------------------------
# Documentation (Pandoc)
# lsqlite3.html = introduction for OneLuaPro + upstream's documentation. The
# filter doc/oneluapro.lua adapts it and compares it with lsqlite3.c.
find_program(PANDOC_EXECUTABLE pandoc DOC "Path to pandoc executable")
if(NOT PANDOC_EXECUTABLE)
  message(FATAL_ERROR "Pandoc not found, it is needed to create lsqlite3.html.")
endif()
file(STRINGS "${SQLEAN_DIR}/include/sqlite3.h" SQLITE_DOTTED_VERSION
  REGEX "^#define SQLITE_VERSION " LIMIT_COUNT 1)
string(REGEX REPLACE "^[^\"]*\"([^\"]*)\".*$" "\\1"
  SQLITE_DOTTED_VERSION "${SQLITE_DOTTED_VERSION}")
set(DOC_INTRO "${PROJECT_BINARY_DIR}/oneluapro.md")
configure_file(doc/oneluapro.md.in "${DOC_INTRO}" @ONLY)
set(LSQLITE3_HTML "${PROJECT_BINARY_DIR}/lsqlite3.html")
add_custom_command(
  OUTPUT "${LSQLITE3_HTML}"
  COMMAND ${PANDOC_EXECUTABLE} "${PATCHED_DIR}/lsqlite3.wiki"
  -f html -t html5 -s --metadata title=lsqlite3 --metadata lang=en
  --metadata "intro=${DOC_INTRO}"
  --metadata "source=${PATCHED_DIR}/lsqlite3.c"
  --lua-filter doc/oneluapro.lua --toc --toc-depth=2
  --embed-resources --css doc/lsqlite3.css -o "${LSQLITE3_HTML}"
  DEPENDS "${DOC_INTRO}" "${PATCHED_DIR}/lsqlite3.wiki"
  "${PATCHED_DIR}/lsqlite3.c" doc/oneluapro.lua doc/lsqlite3.css
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  COMMENT "Converting lsqlite3.wiki to lsqlite3.html"
  VERBATIM
)
add_custom_target(lsqlite3_doc ALL DEPENDS "${LSQLITE3_HTML}")

# ------------------------------------------------------------------------------
# Install
install(TARGETS lsqlite3 RUNTIME DESTINATION ${INSTALL_TOP_CDIR})
install(FILES "${LSQLITE3_HTML}" DESTINATION ${INSTALL_DOCDIR})
install(DIRECTORY examples DESTINATION ${INSTALL_DOCDIR})
install(DIRECTORY spec DESTINATION ${INSTALL_DOCDIR}/test/busted)
install(DIRECTORY test/ DESTINATION ${INSTALL_DOCDIR}/test/lunit)	# "/" omits leading dir
