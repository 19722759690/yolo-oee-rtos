#!/usr/bin/env bash
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

# Adjust these two paths to the remote CANN installation.
REMOTE_CANN_ENV="/usr/local/Ascend/cann/set_env.sh"
REMOTE_CANN_HOME="/usr/local/Ascend/cann-9.2.1"

PROFILE_PATH=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --profilePath)
            [[ $# -ge 2 && -n "$2" ]] || die "--profilePath 后需要填写配置文件路径"
            PROFILE_PATH="$2"
            shift 2
            ;;
        *) die "未知参数: $1" ;;
    esac
done

[[ -n "$PROFILE_PATH" ]] || die "--profilePath is required"
[[ -f "$PROFILE_PATH" ]] || die "配置文件不存在: $PROFILE_PATH"
for cmd in python3 ssh scp tar; do
    command -v "$cmd" >/dev/null 2>&1 || die "本地缺少命令: $cmd"
done

get_config() {
    python3 - "$PROFILE_PATH" "$@" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8-sig") as f:
    value = json.load(f)
for key in sys.argv[2:]:
    value = value[key]
if value is None or value == "":
    raise SystemExit("配置项不能为空: " + ".".join(sys.argv[2:]))
print(value)
PY
}

DEBUG_SERVER=$(get_config projects_config debug debug_server)
DEBUG_USER=$(get_config projects_config debug debug_servername)
DEBUG_PORT=$(get_config projects_config debug debug_port)
TARGET_PATH=$(get_config projects_config debug debug_target_path)
PROJECT_PATH=$(get_config projects_manager project_item project_path)
BOARD_NAME=$(get_config projects_config platform Board)
PLATFORM=$(get_config projects_config platform Platform)


# 配置约定为 IPv4/主机名，可选附加 :GDB端口；SSH 端口取 debug_port。
BOARD_IP="${DEBUG_SERVER%:*}"
[[ -n "$BOARD_IP" && "$BOARD_IP" != -* ]] || die "板卡地址无效"
[[ -n "$DEBUG_USER" && "$DEBUG_USER" != -* ]] || die "SSH 用户无效"
REMOTE="${DEBUG_USER}@${BOARD_IP}"
[[ "$DEBUG_PORT" =~ ^[0-9]+$ ]] || die "SSH 端口必须是数字"
[[ "$PROJECT_PATH" == /* && -d "$PROJECT_PATH" ]] ||
    die "project_path 必须是本地项目根目录的绝对路径"
[[ "$TARGET_PATH" == /* ]] || die "debug_target_path 必须是远端部署父目录的绝对路径"
PROJECT_PATH=$(cd -- "$PROJECT_PATH" && pwd -P)
PROJECT_NAME="${PROJECT_PATH##*/}"
[[ -n "$PROJECT_NAME" ]] || die "不能将文件系统根目录作为项目目录"

# 例如：部署父目录 /root/guo/yolo + 项目名 yolo -> /root/guo/yolo/yolo。
DEPLOY_DIR="${TARGET_PATH%/}/$PROJECT_NAME"
# RESULT_DIR="$PROJECT_PATH/result"
# 每次启动脚本时生成时间标记，精确到毫秒。
RUN_TIME=$(date '+%Y%m%d_%H%M%S_%3N')
RESULT_DIR="$PROJECT_PATH/result/$RUN_TIME"

for item in CMakeLists.txt common src scripts model data; do
    [[ -e "$PROJECT_PATH/$item" ]] || die "样例文件或目录不存在: $PROJECT_PATH/$item"
done
[[ -d "$PROJECT_PATH/include" || -d "$PROJECT_PATH/inc" ]] ||
    die "项目根目录下需要 include 或 inc 头文件目录"
[[ -f "$PROJECT_PATH/model/yolov7x.om" ]] || die "缺少适用于 Ascend310P1 的 model/yolov7x.om"
[[ -f "$PROJECT_PATH/scripts/test.json" ]] || die "缺少 scripts/test.json"
[[ -f "$PROJECT_PATH/scripts/sample_build.sh" ]] || die "缺少 scripts/sample_build.sh"

UPLOAD_ITEMS=(CMakeLists.txt common src scripts model data)
for item in include inc cmake lib modelcustom Makefile; do
    if [[ -e "$PROJECT_PATH/$item" ]]; then
        UPLOAD_ITEMS+=("$item")
    fi
done

# IDE 无法交互输入密码：需预先配置密钥或 ssh-agent，并确认主机指纹。
# BatchMode 使认证失败时直接报错，避免调用不存在的 ssh-askpass。
SSH_OPTS=(-o ConnectTimeout=10 -o BatchMode=yes)
quote_args() {
    python3 -c 'import shlex,sys; print(" ".join(shlex.quote(x) for x in sys.argv[1:]))' "$@"
}
REMOTE_DIR_Q=$(quote_args "$DEPLOY_DIR")
REMOTE_ARGS=$(quote_args "$DEPLOY_DIR" "$REMOTE_CANN_ENV" "$REMOTE_CANN_HOME")


echo "========================================="
echo "  YOLOv7 / Ascend 310P1"
echo "  板卡: $BOARD_NAME / $PLATFORM"
echo "  远端地址: $REMOTE:$DEBUG_PORT"
echo "  本地项目: $PROJECT_PATH"
echo "  远端目录: $DEPLOY_DIR"
echo "========================================="


echo "[1/4] 创建远端部署目录..."
if ! ssh "${SSH_OPTS[@]}" -p "$DEBUG_PORT" "$REMOTE" "mkdir -p -- $REMOTE_DIR_Q"; then
    die "SSH 连接或创建目录失败。请在终端验证登录、主机指纹、密钥认证及远端目录权限。IDE 运行要求无需交互输入密码。"
fi

echo "[2/4] 上传源码、配置、模型和输入数据..."
tar -C "$PROJECT_PATH" -cf - "${UPLOAD_ITEMS[@]}" |
    ssh "${SSH_OPTS[@]}" -p "$DEBUG_PORT" "$REMOTE" "tar -C $REMOTE_DIR_Q -xf -"

echo "[3/4] 在远端编译并运行..."
RUN_STATUS=0
if ssh "${SSH_OPTS[@]}" -p "$DEBUG_PORT" "$REMOTE" \
    "bash -s -- $REMOTE_ARGS" <<'REMOTE_SCRIPT'
set -eo pipefail

DEPLOY_DIR="$1"
CANN_ENV="$2"
CANN_HOME="$3"
mkdir -p "$DEPLOY_DIR/out"
[[ -f "$CANN_ENV" ]] || { echo "ERROR: CANN 环境脚本不存在: $CANN_ENV" >&2; exit 1; }
source "$CANN_ENV"

export DDK_PATH="$CANN_HOME"
export THIRDPART_PATH="$CANN_HOME/thirdpart"

# 函数一：编译程序。
build_model() {
    echo "---------YOLOV7编译运行----------"

    # 导入编译环境路径
    export C_INCLUDE_PATH="$THIRDPART_PATH/include:${C_INCLUDE_PATH}"
    export CPLUS_INCLUDE_PATH="$THIRDPART_PATH/include:${CPLUS_INCLUDE_PATH}"

    export LIBRARY_PATH="$CANN_HOME/aarch64-linux/lib64:${LIBRARY_PATH}"
    export LD_LIBRARY_PATH="$CANN_HOME/aarch64-linux/lib64:${LD_LIBRARY_PATH}"

    cd "$DEPLOY_DIR/scripts"
    bash sample_build.sh 2>&1 | tee ../out/build.log
    echo "---------编译结束----------"


    cd "$DEPLOY_DIR/out"
    [[ -f ./main ]] || {
        echo "ERROR: 编译后未生成 out/main，请检查构建脚本的输出位置" >&2
        exit 1
    }

    echo "YOLOV7编译已成功"
    echo "远端编译日志保存路径：$DEPLOY_DIR/out/build.log"

}



 # 运行
run_model(){

    echo "---------YOLOV7开始运行----------"

    # 导入编译环境路径
    export LD_LIBRARY_PATH="$THIRDPART_PATH/lib:${LD_LIBRARY_PATH}"


    cd "$DEPLOY_DIR/scripts"
    bash sample_run.sh 2>&1 | tee ../out/inference.log
    echo "---------运行结束----------"


    if [[ "$SAMPLE_RUN_STATUS" -ne 0 ]]; then
        echo "ERROR: sample_run.sh 执行失败，退出码：$SAMPLE_RUN_STATUS" >&2
        exit "$SAMPLE_RUN_STATUS"
    fi

    echo "YOLOV7运行已结束"
    echo "远端编译日志保存路径：$DEPLOY_DIR/out/build.log"


}




build_model
run_model


REMOTE_SCRIPT
then
    RUN_STATUS=0
else
    RUN_STATUS=$?
    echo "远端编译或运行失败，退出码: $RUN_STATUS" >&2
fi



echo "[4/4] 拉取执行日志..."
mkdir -p "$RESULT_DIR"
COPY_STATUS=0

# 使用前面定义的 quote_args，处理远端路径。
REMOTE_OUT_Q=$(quote_args "$DEPLOY_DIR/out")

if ssh "${SSH_OPTS[@]}" -p "$DEBUG_PORT" "$REMOTE" \
    "tar -C $REMOTE_OUT_Q -cf - ." |
    tar -C "$RESULT_DIR" -xf -; then
    COPY_STATUS=0
    echo "日志和结果已下载到：$RESULT_DIR"
    if [[ -f "$RESULT_DIR/build.log" ]]; then
        echo "编译日志保存路径：$RESULT_DIR/build.log"
    fi


    if [[ -f "$RESULT_DIR/inference.log" ]]; then
        echo "运行日志保存路径：$RESULT_DIR/inference.log"
    fi
    if [[ -f "$RESULT_DIR/run_exit_code.txt" ]]; then
        echo "运行退出码保存路径：$RESULT_DIR/run_exit_code.txt"
    fi
else
    COPY_STATUS=$?
    echo "结果下载失败，退出码：$COPY_STATUS" >&2
fi

if [[ "$RUN_STATUS" -ne 0 ]]; then
    echo "远端编译或运行失败，请检查终端输出及已下载的日志。" >&2
    exit "$RUN_STATUS"
fi

[[ "$COPY_STATUS" -eq 0 ]] ||
    die "结果下载失败，请检查远端目录: $DEPLOY_DIR/out"

echo "流程结束，结果目录：$RESULT_DIR"