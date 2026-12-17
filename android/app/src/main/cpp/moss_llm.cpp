#include <jni.h>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

#include "llm/llm.hpp"

namespace {

class UtfChars {
 public:
  UtfChars(JNIEnv* env, jstring value) : env_(env), value_(value) {
    if (value_ != nullptr) chars_ = env_->GetStringUTFChars(value_, nullptr);
  }
  ~UtfChars() {
    if (chars_ != nullptr) env_->ReleaseStringUTFChars(value_, chars_);
  }
  const char* get() const { return chars_ == nullptr ? "" : chars_; }
 private:
  JNIEnv* env_;
  jstring value_;
  const char* chars_ = nullptr;
};

void throwMessage(JNIEnv* env, const char* prefix, const std::string& detail) {
  std::string text = std::string(prefix) + detail;
  jstring message = env->NewStringUTF(text.c_str());
  jclass error = env->FindClass("java/lang/IllegalStateException");
  env->ThrowNew(error, message);
  env->DeleteLocalRef(message);
  env->DeleteLocalRef(error);
}

using ChatMessage = MNN::Transformer::ChatMessage;
using Model = MNN::Transformer::Llm;
using ModelPtr = std::unique_ptr<Model, void (*)(Model*)>;

}  // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_app_moss_moss_LocalMnnBridge_generate(
    JNIEnv* env, jclass, jstring config, jobjectArray messages, jint maxTokens) {
  try {
    UtfChars configText(env, config);
    const std::string configPath(configText.get());
    if (configPath.empty()) {
      throwMessage(env, "本地模型路径为空", "");
      return nullptr;
    }

    // One engine per request. It is destroyed even on error, so a later reply
    // cannot inherit the preceding conversation or a partially decoded answer.
    ModelPtr model(Model::createLLM(configPath), Model::destroy);
    if (!model) throw std::runtime_error("原生推理引擎没能创建");
    if (!model->load()) {
      throwMessage(env, "模型没加载成功：",
                   "检查模型文件是否齐全，以及这套权重与 MNN 运行时的版本。详情：" + model->getLog());
      return nullptr;
    }

    MNN::Transformer::ChatMessages history;
    if (messages != nullptr) {
      const jsize count = env->GetArrayLength(messages);
      jclass mapClass = env->FindClass("java/util/Map");
      jmethodID getMethod = env->GetMethodID(
          mapClass, "get", "(Ljava/lang/Object;)Ljava/lang/Object;");
      jstring roleKey = env->NewStringUTF("role");
      jstring textKey = env->NewStringUTF("text");
      for (jsize i = 0; i < count; i++) {
        jobject row = env->GetObjectArrayElement(messages, i);
        if (row == nullptr) continue;
        jobject role = env->CallObjectMethod(row, getMethod, roleKey);
        jobject text = env->CallObjectMethod(row, getMethod, textKey);
        UtfChars roleUtf(env, static_cast<jstring>(role));
        UtfChars textUtf(env, static_cast<jstring>(text));
        if (textUtf.get()[0] != '\0') {
          history.emplace_back(roleUtf.get()[0] == '\0' ? "user" : roleUtf.get(), textUtf.get());
        }
        env->DeleteLocalRef(role);
        env->DeleteLocalRef(text);
        env->DeleteLocalRef(row);
      }
      env->DeleteLocalRef(roleKey);
      env->DeleteLocalRef(textKey);
      env->DeleteLocalRef(mapClass);
    }
    if (history.empty()) {
      throwMessage(env, "没有给本地模型的回复内容", "");
      return nullptr;
    }

    // Keep even a mistaken call bounded. Local draft generation never owns the
    // other chat application and cannot run an unbounded autonomous loop.
    const int limit = (maxTokens <= 0 || maxTokens > 160) ? 96 : maxTokens;
    std::ostringstream output;
    model->response(history, &output, nullptr, limit);
    const std::string text = output.str();
    if (text.empty()) throw std::runtime_error("模型没有生成文字");
    return env->NewStringUTF(text.c_str());
  } catch (const std::exception& e) {
    throwMessage(env, "本机起草失败：", e.what());
  } catch (...) {
    throwMessage(env, "本机起草失败：", "原生推理发生未知错误");
  }
  return nullptr;
}

extern "C" JNIEXPORT jstring JNICALL
Java_app_moss_moss_LocalMnnBridge_libraryStatus(JNIEnv* env, jclass) {
  return env->NewStringUTF("MNN 与 llm 原生库可以加载");
}
