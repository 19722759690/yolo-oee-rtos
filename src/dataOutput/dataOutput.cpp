/**
* Copyright (c) Huawei Technologies Co., Ltd. 2020-2022. All rights reserved.
*
* Licensed under the Apache License, Version 2.0 (the "License");
* you may not use this file except in compliance with the License.
* You may obtain a copy of the License at

* http://www.apache.org/licenses/LICENSE-2.0

* Unless required by applicable law or agreed to in writing, software
* distributed under the License is distributed on an "AS IS" BASIS,
* WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
* See the License for the specific language governing permissions and
* limitations under the License.

* File sample_process.cpp
* Description: 数据处理和输出线程实现，支持多种输出格式
*/
#include <iostream>
#include <fstream>
#include <sys/stat.h>
#include <sys/types.h>
#include "acl/acl.h"
#include "label.h"
#include "dataOutput.h"
#include <sys/time.h>

using namespace std;

namespace {
// 输出视频尺寸配置
const uint32_t kOutputWidth = 540;      // 输出视频宽度
const uint32_t kOutputHeight = 270;     // 输出视频高度
const uint32_t kSleepTime = 500;        // 消息发送失败时的重试间隔（微秒）
uint32_t kWaitTime = 1000;              // imshow显示的等待时间（毫秒）
const uint32_t kOneSec = 1000000;       // 1秒的微秒数
const uint32_t kOneMSec = 1000;         // 1毫秒的微秒数
const uint32_t kCountFps = 100;         // 计算FPS的帧间隔
}

// 构造函数：初始化数据输出线程
DataOutputThread::DataOutputThread(aclrtRunMode& runMode, string outputDataType, 
                                   string outputPath, int postThreadNum)
    :runMode_(runMode), outputDataType_(outputDataType),
    outputPath_(outputPath), shutdown_(0), postNum_(postThreadNum)
{
}

// 析构函数：释放视频输出资源
DataOutputThread::~DataOutputThread() {
    if (outputDataType_ == "video") {
        outputVideo_.release();  // 释放OpenCV视频写入器
    }
}

// ================== 新增关键功能 ==================
// SetOutputVideo函数：初始化视频输出
AclLiteError DataOutputThread::SetOutputVideo()
{
    // 关键修复1：确保输出目录存在
    string outputDir = outputPath_.substr(0, outputPath_.find_last_of('/'));
    if (!outputDir.empty()) {
        struct stat st;
        // 检查目录是否存在
        if (stat(outputDir.c_str(), &st) != 0) {
            // 目录不存在时自动创建
            string cmd = "mkdir -p " + outputDir;
            system(cmd.c_str());
        }
    }
    
    int fps = 25;
    cv::Size outputSize(kOutputWidth, kOutputHeight);
    
    // 关键修复2：尝试多种视频编码器
    // 不同系统和OpenCV版本支持的编码器不同，通过尝试多种提高兼容性
    vector<pair<string, int>> codecs = {
        {"mp4v", cv::VideoWriter::fourcc('m','p','4','v')},  // MP4编码
        {"avc1", cv::VideoWriter::fourcc('a','v','c','1')},  // H.264编码
        {"MJPG", cv::VideoWriter::fourcc('M','J','P','G')},  // Motion JPEG
        {"XVID", cv::VideoWriter::fourcc('X','V','I','D')},  // XVID编码
        {"DIVX", cv::VideoWriter::fourcc('D','I','V','X')},  // DivX编码
        {"h264", cv::VideoWriter::fourcc('h','2','6','4')},  // H.264编码
        {"IYUV", cv::VideoWriter::fourcc('I','Y','U','V')},  // IYUV编码
    };
    
    // 遍历所有编码器尝试打开视频写入器
    for (const auto& codec : codecs) {
        outputVideo_.open(outputPath_, codec.second, fps, outputSize);
        if (outputVideo_.isOpened()) {
            return ACLLITE_OK;  // 成功打开则返回
        }
    }
    
    // 关键修复3：如果MP4格式失败，尝试AVI格式
    // 一些OpenCV版本对MP4支持不好，但AVI格式通常更兼容
    string aviPath = outputPath_;
    size_t dotPos = aviPath.find_last_of('.');
    if (dotPos != string::npos) {
        aviPath = aviPath.substr(0, dotPos) + ".avi";  // 修改文件扩展名为.avi
    }
    
    // 使用MJPG编码器尝试打开AVI文件
    outputVideo_.open(aviPath, cv::VideoWriter::fourcc('M','J','P','G'), fps, outputSize);
    if (outputVideo_.isOpened()) {
        outputPath_ = aviPath;  // 更新输出路径
        return ACLLITE_OK;
    }
    
    return ACLLITE_ERROR;  // 所有尝试都失败
}
// ================================================

// 初始化函数：根据输出类型进行初始化
AclLiteError DataOutputThread::Init()
{
    if (outputDataType_ == "video") {
        AclLiteError ret = SetOutputVideo();
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("SetOutputVideo failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    }
    if (outputDataType_ == "imshow") {
        kWaitTime = 1;  // 图像显示时等待时间设为1毫秒
    }
    return ACLLITE_OK;
}

// 消息处理函数：处理不同类型的消息
AclLiteError DataOutputThread::Process(int msgId, shared_ptr<void> data)
{
    AclLiteError ret = ACLLITE_OK;
    switch (msgId) {
        case MSG_OUTPUT_FRAME:  // 输出帧消息
            RecordQueue(static_pointer_cast<DetectDataMsg>(data));
            DataProcess();
            break;
        case MSG_ENCODE_FINISH:  // 编码完成消息
            shutdown_++;
            if (shutdown_ == postNum_) {
                ShutDownProcess();
            }
            break;
        default:
            ACLLITE_LOG_INFO("Detect PostprocessThread thread ignore msg %d", msgId);
            break;
    }

    return ret;
}

// 关闭处理函数：处理程序退出前的清理工作
AclLiteError DataOutputThread::ShutDownProcess()
{
    for (int i = 0; i < postNum_; i++) {
        if (!postQueue_[i].empty()) {
            shared_ptr<DetectDataMsg> detectDataMsg = postQueue_[i].front();
            ProcessOutput(detectDataMsg);
            postQueue_[i].pop();
        }
    }
    
    // 关键修复4：等待文件写入完成
    if (outputDataType_ == "video") {
        usleep(1000000); // 等待1秒，确保文件完全写入磁盘
    }
    
    if (outputDataType_ != "rtsp") {
        SendMessage(g_MainThreadId, MSG_APP_EXIT, nullptr);
    }
    
    return ACLLITE_OK;
}

// 记录队列函数：将数据放入对应的后处理队列
AclLiteError DataOutputThread::RecordQueue(shared_ptr<DetectDataMsg> detectDataMsg)
{
    if (detectDataMsg->postId >= postNum_) {
        ACLLITE_LOG_ERROR("Support up to 4 post-processing of 1 inputdata.");
        return ACLLITE_ERROR;
    }
    postQueue_[detectDataMsg->postId].push(detectDataMsg);
    return ACLLITE_OK;
}

// 数据处理函数：处理队列中的数据
AclLiteError DataOutputThread::DataProcess()
{
    for (int i = 0; i < postNum_; i++) {
        if (!postQueue_[i].empty()) {
            shared_ptr<DetectDataMsg> detectDataMsg = postQueue_[i].front();
            ProcessOutput(detectDataMsg);
            postQueue_[i].pop();
        }
    }
    return ACLLITE_OK;
}

// 输出处理函数：根据输出类型调用不同的输出方法
AclLiteError DataOutputThread::ProcessOutput(shared_ptr<DetectDataMsg> detectDataMsg)
{
    AclLiteError ret;
    if (outputDataType_ == "video") {
        ret = SaveResultVideo(detectDataMsg);
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("Draw classify result on video failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    } else if (outputDataType_ == "pic") {
        ret = SaveResultPic(detectDataMsg);
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("Draw classify result on pic failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    } else if (outputDataType_ == "stdout") {
        ret = PrintResult(detectDataMsg);
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("stdout result on screen failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    } else if (outputDataType_ == "imshow") {
        ret = SendCVImshow(detectDataMsg);
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("Draw classify result on pic failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    } else if (outputDataType_ == "rtsp") {
        ret = SendImageToRtsp(detectDataMsg);
        if (ret != ACLLITE_OK) {
            ACLLITE_LOG_ERROR("Send image to rtsp failed, error %d", ret);
            return ACLLITE_ERROR;
        }
    }

    return ACLLITE_OK;
}

// ================== 新增关键功能 ==================
// SaveResultVideo函数：保存结果到视频文件
AclLiteError DataOutputThread::SaveResultVideo(shared_ptr<DetectDataMsg> &detectDataMsg)
{
    if (!outputVideo_.isOpened()) {
        ACLLITE_LOG_ERROR("Video writer is not open!");
        return ACLLITE_ERROR;
    }
    
    for(int i = 0; i < detectDataMsg->frame.size(); i++) {
        if (detectDataMsg->frame[i].empty()) {
            continue;  // 跳过空帧
        }
        
        cv::Mat resizedFrame;
        // 调整帧尺寸到输出大小
        cv::resize(detectDataMsg->frame[i], resizedFrame,
                cv::Size(kOutputWidth, kOutputHeight),
                0, 0, cv::INTER_LINEAR);
        
        // 关键修复5：确保帧格式正确
        // OpenCV视频写入器通常需要BGR三通道格式
        if (resizedFrame.channels() == 1) {
            // 灰度图转BGR
            cv::cvtColor(resizedFrame, resizedFrame, cv::COLOR_GRAY2BGR);
        } else if (resizedFrame.channels() == 4) {
            // BGRA（带Alpha通道）转BGR
            cv::cvtColor(resizedFrame, resizedFrame, cv::COLOR_BGRA2BGR);
        }
        
        // 关键修复6：检查转换后的帧是否有效
        if (resizedFrame.empty() || resizedFrame.channels() != 3) {
            continue;  // 格式错误，跳过此帧
        }
        
        // 写入帧到视频文件
        outputVideo_ << resizedFrame;
    }

    return ACLLITE_OK;
}
// ================================================

// 保存结果到图片文件
AclLiteError DataOutputThread::SaveResultPic(shared_ptr<DetectDataMsg> &detectDataMsg)
{
    for(int i = 0; i < detectDataMsg->frame.size(); i++) {
        stringstream sstream;
        sstream.str("");
        sstream << "../out/channel_" << detectDataMsg->channelId
            << "_out_pic_" << detectDataMsg->msgNum << i << ".jpg";
        cv::imwrite(sstream.str(), detectDataMsg->frame[i]);
    }
    return ACLLITE_OK;
}

// 打印结果到标准输出
AclLiteError DataOutputThread::PrintResult(shared_ptr<DetectDataMsg> &detectDataMsg)
{
    for(int i = 0; i < detectDataMsg->textPrint.size(); i++) {
        // 获取当前时间
        timeval tv;
        gettimeofday(&tv, 0);
        int64_t now = ((int64_t)tv.tv_sec * kOneSec + (int64_t)tv.tv_usec) / kOneMSec;
        if (lastDecodeTime_ == 0) {
            lastDecodeTime_ = now;
        }
        uint32_t lastIntervalTime = now - lastDecodeTime_;
        lastDecodeTime_ = now;
        detectDataMsg->textPrint[i] = detectDataMsg->textPrint[i] + "[" + to_string(lastIntervalTime) + "ms]";
        if (!(frameCnt_ % kCountFps)) {
            if (lastRecordTime_ == 0) {
                lastRecordTime_ = now;
            } else {
                uint32_t fps = kCountFps / ((now - lastRecordTime_) / kOneMSec);
                lastRecordTime_ = now;
                detectDataMsg->textPrint[i] = detectDataMsg->textPrint[i] + "[fps:" + to_string(fps) + "]";
            }
        }
        frameCnt_++;
        cout<<detectDataMsg->textPrint[i]<<endl;
    }
    return ACLLITE_OK;
}

// 使用OpenCV显示图像
AclLiteError DataOutputThread::SendCVImshow(shared_ptr<DetectDataMsg> &detectDataMsg)
{
    int32_t channelId = detectDataMsg->channelId;
    string windowName = "frame_" + to_string(channelId);

    if (detectDataMsg->frame.empty()) 
    {
        cv::destroyWindow(windowName);
        return ACLLITE_OK;
    }

    for(int i = 0; i < detectDataMsg->frame.size(); i++) 
    {
        cv::resize(detectDataMsg->frame[i], detectDataMsg->frame[i], cv::Size(kOutputWidth, kOutputHeight));
        cv::imshow(windowName, detectDataMsg->frame[i]);
        cv::waitKey(kWaitTime);
    }
    return ACLLITE_OK;
}

// 发送显示消息
AclLiteError DataOutputThread::DisplayMsgSend(shared_ptr<DetectDataMsg> detectDataMsg)
{
    AclLiteError ret;
    while (1) {
        if (outputDataType_ == "rtsp") {
            ret = SendMessage(detectDataMsg->rtspDisplayThreadId, MSG_RTSP_DISPLAY, detectDataMsg);
        }
        if (ret == ACLLITE_ERROR_ENQUEUE) {
            usleep(kSleepTime);
            continue;
        } else if (ret == ACLLITE_OK) {
            break;
        } else {
            ACLLITE_LOG_ERROR("Send rtsp display message failed, error %d", ret);
            return ret;
        }
    }

    return ACLLITE_OK;
}

// 发送图像到RTSP流
AclLiteError DataOutputThread::SendImageToRtsp(shared_ptr<DetectDataMsg> &detectDataMsg)
{
    AclLiteError ret = DisplayMsgSend(detectDataMsg);
    if (ret != ACLLITE_OK) {
        ACLLITE_LOG_ERROR("Send display msg failed");
        return ACLLITE_ERROR;
    }

    return ACLLITE_OK;
}
