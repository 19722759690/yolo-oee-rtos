cmake_minimum_required(VERSION 3.10)
project(yolo)

# 默认构建类型（如果未指定，默认 Release）
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE "Release")
endif()

message("Build type: ${CMAKE_BUILD_TYPE}")

# 查找源文件
file(GLOB SOURCES "${CMAKE_BINARY_DIR}/../src/*.cpp")

# 添加额外源文件


# 添加一个可执行文件
add_executable(main ${SOURCES})

# 添加头文件目录
# 初始化头文件目录列表
set(INCLUDE_DIRS
    ${CMAKE_SOURCE_DIR}/../include/inner
)

target_include_directories(main PRIVATE ${INCLUDE_DIRS})

#添加库文件
# 指定库文件目录
link_directories(${CMAKE_SOURCE_DIR}/../lib)
# 动态获取库文件并提取库名
file(GLOB LIB_FILES "${CMAKE_SOURCE_DIR}/../lib/*.a" "${CMAKE_SOURCE_DIR}/../lib/*.so")
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  file(GLOB LIB_FILES_DEBUG "${CMAKE_SOURCE_DIR}/../lib/debug/*.a" "${CMAKE_SOURCE_DIR}/../lib/debug/*.so")
  list(APPEND LIB_FILES ${LIB_FILES_DEBUG})
else()
  file(GLOB LIB_FILES_RELEASE "${CMAKE_SOURCE_DIR}/../lib/release/*.a" "${CMAKE_SOURCE_DIR}/../lib/release/*.so")
  list(APPEND LIB_FILES ${LIB_FILES_RELEASE})
endif()
set(LIBRARIES "")
foreach(LIB_FILE ${LIB_FILES})
    get_filename_component(LIB_FILENAME ${LIB_FILE} NAME)
    # 处理静态库（.a）
    if(LIB_FILENAME MATCHES "\\.a$")
        string(REGEX REPLACE "^lib(.*)\\.a$" "\\1" LIB_NAME ${LIB_FILENAME})
    # 处理动态库（.so）
    elseif(LIB_FILENAME MATCHES "\\.so$")
        string(REGEX REPLACE "^lib(.*)\\.so$" "\\1" LIB_NAME ${LIB_FILENAME})
    endif()
    list(APPEND LIBRARIES ${LIB_NAME})
endforeach()

# 链接所有lib库文件
target_link_libraries(main PRIVATE ${LIB_FILES})

# 添加库文件目录和库文件
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    # 添加 debug 库文件目录
    
    
    # 添加 debug 库文件
    
    
    # 动态库运行时搜索路径(rpath),取自依赖的 target_dir
    # 用户自定义路径优先，然后是 $ORIGIN/lib（如果有 ORIGIN 路径）
    set(RPATH_DIRS "")
    
    
    if(RPATH_DIRS)
        set_target_properties(main PROPERTIES
            BUILD_RPATH "${RPATH_DIRS}"
        )
    endif()
    
    # clean 时一并删除拷贝到输出目录 lib/ 下的 .so
    if(CLEAN_LIB_DIRS)
        set_property(TARGET main APPEND PROPERTY ADDITIONAL_CLEAN_FILES ${CLEAN_LIB_DIRS})
    endif()
    
else()
    # 添加 release 库文件目录
    
    
    # 添加 release 库文件
    
    
    # 动态库运行时搜索路径(rpath),取自依赖的 target_dir
    # 用户自定义路径优先，然后是 $ORIGIN/lib（如果有 ORIGIN 路径）
    set(RPATH_DIRS "")
    
    
    if(RPATH_DIRS)
        set_target_properties(main PROPERTIES
            BUILD_RPATH "${RPATH_DIRS}"
        )
    endif()
    
    # clean 时一并删除拷贝到输出目录 lib/ 下的 .so
    if(CLEAN_LIB_DIRS)
        set_property(TARGET main APPEND PROPERTY ADDITIONAL_CLEAN_FILES ${CLEAN_LIB_DIRS})
    endif()
endif()

#参数选项
# 设置不同构建类型的编译选项（C++ 语言）
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    # Debug 模式：-g 调试符号，-O0 禁用优化，定义 DEBUG 宏
    target_compile_definitions(main PRIVATE DEBUG)
    set(CMAKE_CXX_FLAGS_DEBUG "${CMAKE_CXX_FLAGS_DEBUG} -g -O0 -Wall")
else()
    # Release 模式：-O2 优化，定义 NDEBUG 宏（禁用 assert）
    target_compile_definitions(main PRIVATE NDEBUG)
    set(CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE} -O2 -Wall")
endif()

# 设置输出目录（bin/）
set_target_properties(main PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/../bin"
)

set_target_properties(main PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_BINARY_DIR}/../bin/debug"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/../bin/release"
)