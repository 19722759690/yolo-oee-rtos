ARCH ?= x86

ifneq ($(ARCH),x86)
  ifneq ($(SDKTARGETSYSROOT),)
     CC := $(CXX)
  else
    CC = g++
  endif
else
  CC = g++
endif

# 生成模式. BUILD_TYPE默认是debug模式, Release代表release模式. make BUILD_TYPE=release
BUILD_TYPE ?= debug
LFLAGS = 

current_path := $(shell pwd)
#源文件目录SRC_DIR
SRC_DIRS := $(current_path)/src
SRC_C_EXTRA :=


# 添加头文件，包括添加依赖库（静态库、动态库）对应的头文件
HEADERS := 
# HEADERS += $(current_path)/../../LibGRP/cLib20260119-01/include/demo_utils.h    # sample, 不同组子工程
# HEADERS += $(current_path)/../cLib20260119-02/include/demo_utils.h    # sample, 同组子工程


# 添加项目外部头文件: test_funs.h 已复制到include/inner, 可直接引用    # sample

INCLUDE_DIRS := $(current_path)/include/inner
EXTRACTED_DIRS := $(sort $(dir $(HEADERS)))
INCLUDE_DIRS += $(EXTRACTED_DIRS)

LIBRARY_DIRS := $(current_path)/lib
LIBRARIES := 

# 添加关联子工程的库目录（debug）
LIBRARY_DIRS_DEBUG :=
# LIBRARY_DIRS_DEBUG += $(current_path)/../../LibGRP/cLib20260119-01/lib/debug    # sample


LIBRARIES_DEBUG :=
# 添加关联子工程的库目标文件（debug）
# LIBRARIES_DEBUG += -ldemo_utils     # sample


# RPATH 设置（debug）：用户自定义路径优先，然后是 $ORIGIN/lib
RPATH_FLAGS_DEBUG :=



# 添加关联子工程的库目录（release）
LIBRARY_DIRS_RELEASE :=
# LIBRARY_DIRS_RELEASE += $(current_path)/../../LibGRP/cLib20260119-01/lib/release   # sample


LIBRARIES_RELEASE :=
# 添加关联子工程的库目标文件（release）
# LIBRARIES_RELEASE += -ldemo_utils    # sample


# RPATH 设置（release）：用户自定义路径优先，然后是 $ORIGIN/lib
RPATH_FLAGS_RELEASE :=



ifeq ($(BUILD_TYPE), debug)
    LIBRARY_DIRS := $(LIBRARY_DIRS)/debug
    LIBRARY_DIRS += $(LIBRARY_DIRS_DEBUG)
    LIBRARIES += $(LIBRARIES_DEBUG)
    LFLAGS += $(RPATH_FLAGS_DEBUG)
    LIB_DEP_COPY := $(LIB_DEP_COPY_DEBUG)
else
    LIBRARY_DIRS := $(LIBRARY_DIRS)/release
    LIBRARY_DIRS += $(LIBRARY_DIRS_RELEASE)
    LIBRARIES += $(LIBRARIES_RELEASE)
    LFLAGS += $(RPATH_FLAGS_RELEASE)
    LIB_DEP_COPY := $(LIB_DEP_COPY_RELEASE)
endif

$(info LIBRARY_DIRS value: [$(LIBRARY_DIRS)])
$(info LIBRARIES value: [$(LIBRARIES)])

BUILD_DIR = $(current_path)/bin/${BUILD_TYPE}

CFLAGS := 
CFLAGS += $(addprefix -I,$(INCLUDE_DIRS))
CFLAGS += $(addprefix -L,$(LIBRARY_DIRS))
CFLAGS += $(LIBRARIES)

ifeq ($(BUILD_TYPE), debug)
    # debug
    CFLAGS += -g -O0 -DDEBUG  # 调试模式：包含调试符号，禁用优化
else
    # release
    CFLAGS += -O2 -DNDEBUG    # 发布模式：优化级别 2，禁用调试宏
    # LFLAGS += -static
endif

SRC := $(wildcard $(foreach dir,$(SRC_DIRS),$(dir)/*.cpp))
SRC += $(SRC_C_EXTRA)



BUILD_FILE_DIR :=$(current_path)/build
OBJ := $(patsubst $(current_path)/src/%.cpp,$(BUILD_FILE_DIR)/%.o,$(SRC))

TARGET := $(BUILD_DIR)/main
all: $(TARGET)

$(TARGET): $(OBJ)
	@mkdir -p $(BUILD_DIR)
	$(CC) -o $@ $^ $(CFLAGS) $(LFLAGS)
	@echo "Built Output TARGET: $(TARGET)"
	# 拷贝依赖的动态库到输出目录 lib/,与 rpath ($$ORIGIN/lib) 对应,便于部署到板子
	@mkdir -p $(BUILD_DIR)/lib
	@if [ -n "$(LIB_DEP_COPY)" ]; then cp -f $(LIB_DEP_COPY) $(BUILD_DIR)/lib/; fi


$(BUILD_FILE_DIR)/%.o: $(current_path)/src/%.cpp
	$(CC) $(CFLAGS) -c $< -o $@
	@echo "Object file $@ compiled successfully"

clean:
	rm -rf $(TARGET)
	find . -type f -name "*.o" -exec rm -f {} +
	rm -rf $(BUILD_DIR)/lib
	@echo "Cleaned all generated files"
  
.PHONY: all clean