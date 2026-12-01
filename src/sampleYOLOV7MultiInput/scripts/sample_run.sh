#!/bin/bash
ScriptPath="$( cd "$(dirname "$BASH_SOURCE")" ; pwd -P )"

export LD_LIBRARY_PATH=/usr/local/Ascend/cann-9.0.0/thirdpart/lib:$LD_LIBRARY_PATH
echo "[INFO] The sample starts to run"
running_command="./main ../scripts/test.json"
cd ${ScriptPath}/../out
${running_command}
if [ $? -ne 0 ];then
    echo "[INFO] The program runs failed"
else
    echo "[INFO] The program runs successfully"
fi
