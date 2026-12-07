#if defined(DM_PLATFORM_ANDROID)

#include "bridge.h"
#include <dmsdk/sdk.h>
#include <dmsdk/dlib/android.h>
#include <dmsdk/graphics/graphics_native.h>

namespace yandexads {

static jobject bridge = 0;
static jmethodID submitMethod = 0;
static jmethodID disposeMethod = 0;
static const char* const kBridgeClass = "com.defold.extension.qb.ads.AdsBridge";

/// Снимает исключение JNI и возвращает true, если вызов завершился ошибкой.
static bool ClearException(JNIEnv* env) {
    if (!env->ExceptionCheck()) {
        return false;
    }
    env->ExceptionClear();
    return true;
}

/// Принимает код ошибки и UTF-8-ответ Java в любом потоке SDK.
static void JNICALL OnComplete(JNIEnv* env, jclass, jlong id, jstring code, jbyteArray data) {
    std::string error;
    if (code) {
        const char* value = env->GetStringUTFChars(code, 0);
        if (!value) {
            ClearException(env);
            Complete(id, "sdk_error", "Не удалось прочитать код ошибки Android");
            return;
        }
        error = value;
        env->ReleaseStringUTFChars(code, value);
    }
    std::string payload;
    if (data) {
        payload.resize(env->GetArrayLength(data));
        if (!payload.empty()) {
            env->GetByteArrayRegion(data, 0, payload.size(), reinterpret_cast<jbyte*>(&payload[0]));
        }
    }
    if (ClearException(env)) {
        Complete(id, "sdk_error", "Не удалось прочитать ответ Android");
    } else {
        Complete(id, std::move(error), std::move(payload));
    }
}

/// Передаёт UTF-8-событие Java без обращения к Lua в потоке Android.
static void JNICALL OnEvent(JNIEnv* env, jclass, jbyteArray data, jboolean critical) {
    if (!data) return;
    const jsize size = env->GetArrayLength(data);
    if (size > 64 * 1024) return;
    std::string payload(size, '\0');
    if (size) env->GetByteArrayRegion(data, 0, size, reinterpret_cast<jbyte*>(&payload[0]));
    if (!ClearException(env)) Emit(std::move(payload), critical);
}

/// Загружает Java-адаптер и связывает методы команд, завершения и событий JNI.
bool InitializePlatform() {
    dmAndroid::ThreadAttacher thread;
    JNIEnv* env = thread.GetEnv();
    if (!env) {
        return false;
    }
    jobject activity = dmGraphics::GetNativeAndroidActivity();
    if (!activity) {
        return false;
    }
    jclass type = dmAndroid::LoadClass(env, activity, kBridgeClass);
    if (ClearException(env) || !type) {
        dmLogError("YandexAds: failed to load Android bridge");
        return false;
    }

    JNINativeMethod nativeMethods[] = {
        {const_cast<char*>("complete"), const_cast<char*>("(JLjava/lang/String;[B)V"), reinterpret_cast<void*>(OnComplete)},
        {const_cast<char*>("event"), const_cast<char*>("([BZ)V"), reinterpret_cast<void*>(OnEvent)}
    };
    jmethodID constructor = env->GetMethodID(type, "<init>", "(Landroid/app/Activity;)V");
    if (!ClearException(env) && constructor) {
        submitMethod = env->GetMethodID(type, "submit", "(JLjava/lang/String;[B)Z");
        disposeMethod = env->GetMethodID(type, "dispose", "()V");
        if (!ClearException(env) && submitMethod && disposeMethod && env->RegisterNatives(type, nativeMethods, 2) == JNI_OK) {
            jobject local = env->NewObject(type, constructor, activity);
            if (!ClearException(env) && local) {
                bridge = env->NewGlobalRef(local);
                env->DeleteLocalRef(local);
            }
        }
    }
    env->DeleteLocalRef(type);
    if (ClearException(env) || !bridge) {
        dmLogError("YandexAds: failed to initialize Android bridge");
        return false;
    }
    return true;
}

/// Передаёт байты JSON Java-очереди, сохраняя UTF-8 без преобразования через JNI Modified UTF-8.
bool Submit(uint64_t id, const char* operation, const char* json, size_t size) {
    dmAndroid::ThreadAttacher thread;
    JNIEnv* env = thread.GetEnv();
    if (!env || !bridge) {
        return false;
    }
    jstring name = env->NewStringUTF(operation);
    if (ClearException(env) || !name) {
        return false;
    }
    jbyteArray bytes = env->NewByteArray(size);
    bool accepted = false;
    if (!ClearException(env) && bytes) {
        env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte*>(json));
        if (!ClearException(env)) {
            accepted = env->CallBooleanMethod(bridge, submitMethod, static_cast<jlong>(id), name, bytes);
            if (ClearException(env)) {
                accepted = false;
            }
        }
        env->DeleteLocalRef(bytes);
    }
    env->DeleteLocalRef(name);
    return accepted;
}

/// Отпускает JNI-ссылку. Фоновые ответы отсеиваются по id.
void FinalizePlatform() {
    dmAndroid::ThreadAttacher thread;
    if (thread.GetEnv() && bridge) {
        thread.GetEnv()->CallVoidMethod(bridge, disposeMethod);
        ClearException(thread.GetEnv());
        thread.GetEnv()->DeleteGlobalRef(bridge);
    }
    bridge = 0;
    submitMethod = 0;
    disposeMethod = 0;
}

}

#endif

