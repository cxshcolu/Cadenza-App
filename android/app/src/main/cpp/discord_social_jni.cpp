#include <jni.h>
#include <dlfcn.h>
#include <android/log.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <queue>
#include <string>
#include <thread>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "CadenzaDiscord", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "CadenzaDiscord", __VA_ARGS__)

struct DiscordString { uint8_t* ptr; size_t size; };
struct Opaque { void* opaque; };

static DiscordString to_dstr(const std::string& s) {
    return DiscordString{ reinterpret_cast<uint8_t*>(const_cast<char*>(s.data())), s.size() };
}
static std::string from_dstr(DiscordString s) {
    if (!s.ptr || s.size == 0) return {};
    return std::string(reinterpret_cast<const char*>(s.ptr), s.size);
}

using FnFree = void (*)(void*);
using FnAuthCb = void (*)(Opaque*, DiscordString, DiscordString, void*);
using FnTokenCb = void (*)(Opaque*, DiscordString, DiscordString, int32_t, int32_t, DiscordString, void*);
using FnSimpleCb = void (*)(Opaque*, void*);
using FnStatusCb = void (*)(int32_t, int32_t, int32_t, void*);
using FnExpiredCb = void (*)(void*);

struct DiscordApi {
    void (*RunCallbacks)();
    void (*Client_Init)(Opaque*);
    void (*Client_Drop)(Opaque*);
    void (*Client_SetApplicationId)(Opaque*, uint64_t);
    void (*Client_SetStatusChangedCallback)(Opaque*, FnStatusCb, FnFree, void*);
    void (*Client_SetTokenExpirationCallback)(Opaque*, FnExpiredCb, FnFree, void*);
    void (*Client_CreateAuthorizationCodeVerifier)(Opaque*, Opaque*);
    void (*Client_GetDefaultPresenceScopes)(DiscordString*);
    void (*Client_Authorize)(Opaque*, Opaque*, FnAuthCb, FnFree, void*);
    void (*Client_GetToken)(Opaque*, uint64_t, DiscordString, DiscordString, DiscordString, FnTokenCb, FnFree, void*);
    void (*Client_RefreshToken)(Opaque*, uint64_t, DiscordString, FnTokenCb, FnFree, void*);
    void (*Client_UpdateToken)(Opaque*, int32_t, DiscordString, FnSimpleCb, FnFree, void*);
    void (*Client_Connect)(Opaque*);
    void (*Client_Disconnect)(Opaque*);
    void (*Client_RevokeToken)(Opaque*, uint64_t, DiscordString, FnSimpleCb, FnFree, void*);
    void (*Client_UpdateRichPresence)(Opaque*, Opaque*, FnSimpleCb, FnFree, void*);
    void (*Client_ClearRichPresence)(Opaque*);
    bool (*ClientResult_Successful)(Opaque*);
    void (*ClientResult_Error)(Opaque*, DiscordString*);
    void (*Verifier_Verifier)(Opaque*, DiscordString*);
    void (*Verifier_Challenge)(Opaque*, Opaque*);
    void (*Verifier_Drop)(Opaque*);
    void (*Challenge_Drop)(Opaque*);
    void (*AuthArgs_Init)(Opaque*);
    void (*AuthArgs_Drop)(Opaque*);
    void (*AuthArgs_SetClientId)(Opaque*, uint64_t);
    void (*AuthArgs_SetScopes)(Opaque*, DiscordString);
    void (*AuthArgs_SetCodeChallenge)(Opaque*, Opaque*);
    void (*Activity_Init)(Opaque*);
    void (*Activity_Drop)(Opaque*);
    void (*Activity_SetName)(Opaque*, DiscordString);
    void (*Activity_SetType)(Opaque*, int32_t);
    void (*Activity_SetDetails)(Opaque*, DiscordString*);
    void (*Activity_SetState)(Opaque*, DiscordString*);
    void (*Activity_SetAssets)(Opaque*, Opaque*);
    void (*Activity_SetTimestamps)(Opaque*, Opaque*);
    void (*Activity_SetSupportedPlatforms)(Opaque*, int32_t);
    void (*Assets_Init)(Opaque*);
    void (*Assets_Drop)(Opaque*);
    void (*Assets_SetLargeImage)(Opaque*, DiscordString*);
    void (*Assets_SetLargeText)(Opaque*, DiscordString*);
    void (*Assets_SetSmallImage)(Opaque*, DiscordString*);
    void (*Assets_SetSmallText)(Opaque*, DiscordString*);
    void (*Timestamps_Init)(Opaque*);
    void (*Timestamps_Drop)(Opaque*);
    void (*Timestamps_SetStart)(Opaque*, uint64_t);
    void (*Timestamps_SetEnd)(Opaque*, uint64_t);
};

static DiscordApi g_api{};
static bool g_api_loaded = false;
static JavaVM* g_vm = nullptr;
static jobject g_callback_obj = nullptr;
static jmethodID g_on_event_mid = nullptr;

static std::atomic<int> g_status{0}; // 0=disconnected, 1=connecting, 2=connected
static std::mutex g_mtx;
static std::condition_variable g_cv;

struct PresenceData {
    bool clear = false;
    std::string title;
    std::string artist;
    std::string album;
    std::string coverUrl;
    std::string smallImageUrl;
    std::string smallText;
    int64_t startMs = 0;
    int64_t endMs = 0;
    int32_t kind = 2; // 2 = Listening
};

struct Command {
    enum Type { Authorize, Restore, Disconnect, SetPresence } type;
    uint64_t appId = 0;
    std::string access;
    std::string refresh;
    PresenceData presence;
};

static std::queue<Command> g_cmds;
static bool g_started = false;

static Opaque g_client{nullptr};
static uint64_t g_app_id = 0;
static std::string g_verifier;
static std::string g_access;
static std::string g_refresh;
static bool g_ready = false;
static bool g_has_wanted = false;
static PresenceData g_wanted;

static void emit_to_kotlin(const char* kind, const std::string& a, const std::string& b) {
    if (!g_vm || !g_callback_obj || !g_on_event_mid) return;
    JNIEnv* env = nullptr;
    bool attached = false;
    if (g_vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) != JNI_OK) {
        if (g_vm->AttachCurrentThread(&env, nullptr) != JNI_OK) return;
        attached = true;
    }
    jstring jk = env->NewStringUTF(kind);
    jstring ja = env->NewStringUTF(a.c_str());
    jstring jb = env->NewStringUTF(b.c_str());
    env->CallVoidMethod(g_callback_obj, g_on_event_mid, jk, ja, jb);
    env->DeleteLocalRef(jk);
    env->DeleteLocalRef(ja);
    env->DeleteLocalRef(jb);
    if (env->ExceptionCheck()) env->ExceptionClear();
    if (attached) g_vm->DetachCurrentThread();
}

static void on_noop(Opaque*, void*) {}

static void push_presence_now(const PresenceData& p) {
    if (p.clear) {
        g_api.Client_ClearRichPresence(&g_client);
        return;
    }
    Opaque act{nullptr};
    g_api.Activity_Init(&act);
    g_api.Activity_SetName(&act, to_dstr("Cadenza"));
    g_api.Activity_SetType(&act, p.kind);
    if (!p.title.empty()) {
        auto s = to_dstr(p.title);
        g_api.Activity_SetDetails(&act, &s);
    }
    if (!p.artist.empty()) {
        auto s = to_dstr(p.artist);
        g_api.Activity_SetState(&act, &s);
    }
    if (!p.coverUrl.empty() || !p.smallImageUrl.empty()) {
        Opaque assets{nullptr};
        g_api.Assets_Init(&assets);
        if (!p.coverUrl.empty()) {
            auto img = to_dstr(p.coverUrl);
            g_api.Assets_SetLargeImage(&assets, &img);
            if (!p.album.empty()) {
                auto txt = to_dstr(p.album);
                g_api.Assets_SetLargeText(&assets, &txt);
            }
        }
        if (!p.smallImageUrl.empty() && g_api.Assets_SetSmallImage) {
            auto simg = to_dstr(p.smallImageUrl);
            g_api.Assets_SetSmallImage(&assets, &simg);
            if (!p.smallText.empty() && g_api.Assets_SetSmallText) {
                auto stxt = to_dstr(p.smallText);
                g_api.Assets_SetSmallText(&assets, &stxt);
            }
        }
        g_api.Activity_SetAssets(&act, &assets);
        g_api.Assets_Drop(&assets);
    }
    if (p.startMs > 0 || p.endMs > 0) {
        Opaque ts{nullptr};
        g_api.Timestamps_Init(&ts);
        if (p.startMs > 0) g_api.Timestamps_SetStart(&ts, static_cast<uint64_t>(p.startMs));
        if (p.endMs > 0) g_api.Timestamps_SetEnd(&ts, static_cast<uint64_t>(p.endMs));
        g_api.Activity_SetTimestamps(&act, &ts);
        g_api.Timestamps_Drop(&ts);
    }
    g_api.Activity_SetSupportedPlatforms(&act, 1 | 8 | 16);
    g_api.Client_UpdateRichPresence(&g_client, &act, on_noop, nullptr, nullptr);
    g_api.Activity_Drop(&act);
}

static void on_update_token(Opaque* res, void*) {
    if (g_api.ClientResult_Successful(res)) {
        g_api.Client_Connect(&g_client);
    } else {
        DiscordString err{nullptr, 0};
        g_api.ClientResult_Error(res, &err);
        LOGE("UpdateToken failed: %s", from_dstr(err).c_str());
        g_status.store(0);
        emit_to_kotlin("status", "0", "");
    }
}

static void on_token(Opaque* res, DiscordString access, DiscordString refresh, int32_t tokenType, int32_t, DiscordString, void*) {
    if (!g_api.ClientResult_Successful(res)) {
        DiscordString err{nullptr, 0};
        g_api.ClientResult_Error(res, &err);
        g_status.store(0);
        emit_to_kotlin("error", from_dstr(err), "");
        return;
    }
    g_access = from_dstr(access);
    auto r = from_dstr(refresh);
    if (!r.empty()) g_refresh = r;
    emit_to_kotlin("tokens", g_access, g_refresh);
    g_api.Client_UpdateToken(&g_client, tokenType, to_dstr(g_access), on_update_token, nullptr, nullptr);
}

static void on_authorize(Opaque* res, DiscordString code, DiscordString redirect, void*) {
    if (!g_api.ClientResult_Successful(res)) {
        DiscordString err{nullptr, 0};
        g_api.ClientResult_Error(res, &err);
        g_status.store(0);
        auto msg = from_dstr(err);
        emit_to_kotlin("error", msg.empty() ? "Discord authorization cancelled." : msg, "");
        return;
    }
    emit_to_kotlin("authorized", "", "");
    g_api.Client_GetToken(&g_client, g_app_id, code, to_dstr(g_verifier), redirect, on_token, nullptr, nullptr);
}

static void on_status(int32_t st, int32_t, int32_t, void*) {
    LOGI("Status changed: %d", st);
    if (st == 3) {
        g_ready = true;
        g_status.store(2);
        emit_to_kotlin("status", "2", "");
        if (g_has_wanted) push_presence_now(g_wanted);
    } else if (st == 1 || st == 2 || st == 4) {
        g_ready = false;
        g_status.store(1);
        emit_to_kotlin("status", "1", "");
    } else {
        g_ready = false;
        g_status.store(0);
        emit_to_kotlin("status", "0", "");
    }
}

static void on_expired(void*) {
    if (!g_refresh.empty() && g_app_id != 0) {
        g_api.Client_RefreshToken(&g_client, g_app_id, to_dstr(g_refresh), on_token, nullptr, nullptr);
    }
}

static bool load_discord_api() {
    if (g_api_loaded) return true;
    void* lib = dlopen("libdiscord_partner_sdk.so", RTLD_NOW | RTLD_GLOBAL);
    if (!lib) {
        LOGE("dlopen libdiscord_partner_sdk.so failed: %s", dlerror());
        return false;
    }
#define LOAD(field, sym) \
    g_api.field = reinterpret_cast<decltype(g_api.field)>(dlsym(lib, sym)); \
    if (!g_api.field) { LOGE("Missing symbol %s", sym); return false; }

    LOAD(RunCallbacks, "Discord_RunCallbacks");
    LOAD(Client_Init, "Discord_Client_Init");
    LOAD(Client_Drop, "Discord_Client_Drop");
    LOAD(Client_SetApplicationId, "Discord_Client_SetApplicationId");
    LOAD(Client_SetStatusChangedCallback, "Discord_Client_SetStatusChangedCallback");
    LOAD(Client_SetTokenExpirationCallback, "Discord_Client_SetTokenExpirationCallback");
    LOAD(Client_CreateAuthorizationCodeVerifier, "Discord_Client_CreateAuthorizationCodeVerifier");
    LOAD(Client_GetDefaultPresenceScopes, "Discord_Client_GetDefaultPresenceScopes");
    LOAD(Client_Authorize, "Discord_Client_Authorize");
    LOAD(Client_GetToken, "Discord_Client_GetToken");
    LOAD(Client_RefreshToken, "Discord_Client_RefreshToken");
    LOAD(Client_UpdateToken, "Discord_Client_UpdateToken");
    LOAD(Client_Connect, "Discord_Client_Connect");
    LOAD(Client_Disconnect, "Discord_Client_Disconnect");
    LOAD(Client_RevokeToken, "Discord_Client_RevokeToken");
    LOAD(Client_UpdateRichPresence, "Discord_Client_UpdateRichPresence");
    LOAD(Client_ClearRichPresence, "Discord_Client_ClearRichPresence");
    LOAD(ClientResult_Successful, "Discord_ClientResult_Successful");
    LOAD(ClientResult_Error, "Discord_ClientResult_Error");
    LOAD(Verifier_Verifier, "Discord_AuthorizationCodeVerifier_Verifier");
    LOAD(Verifier_Challenge, "Discord_AuthorizationCodeVerifier_Challenge");
    LOAD(Verifier_Drop, "Discord_AuthorizationCodeVerifier_Drop");
    LOAD(Challenge_Drop, "Discord_AuthorizationCodeChallenge_Drop");
    LOAD(AuthArgs_Init, "Discord_AuthorizationArgs_Init");
    LOAD(AuthArgs_Drop, "Discord_AuthorizationArgs_Drop");
    LOAD(AuthArgs_SetClientId, "Discord_AuthorizationArgs_SetClientId");
    LOAD(AuthArgs_SetScopes, "Discord_AuthorizationArgs_SetScopes");
    LOAD(AuthArgs_SetCodeChallenge, "Discord_AuthorizationArgs_SetCodeChallenge");
    LOAD(Activity_Init, "Discord_Activity_Init");
    LOAD(Activity_Drop, "Discord_Activity_Drop");
    LOAD(Activity_SetName, "Discord_Activity_SetName");
    LOAD(Activity_SetType, "Discord_Activity_SetType");
    LOAD(Activity_SetDetails, "Discord_Activity_SetDetails");
    LOAD(Activity_SetState, "Discord_Activity_SetState");
    LOAD(Activity_SetAssets, "Discord_Activity_SetAssets");
    LOAD(Activity_SetTimestamps, "Discord_Activity_SetTimestamps");
    LOAD(Activity_SetSupportedPlatforms, "Discord_Activity_SetSupportedPlatforms");
    LOAD(Assets_Init, "Discord_ActivityAssets_Init");
    LOAD(Assets_Drop, "Discord_ActivityAssets_Drop");
    LOAD(Assets_SetLargeImage, "Discord_ActivityAssets_SetLargeImage");
    LOAD(Assets_SetLargeText, "Discord_ActivityAssets_SetLargeText");
    g_api.Assets_SetSmallImage = reinterpret_cast<decltype(g_api.Assets_SetSmallImage)>(dlsym(lib, "Discord_ActivityAssets_SetSmallImage"));
    g_api.Assets_SetSmallText = reinterpret_cast<decltype(g_api.Assets_SetSmallText)>(dlsym(lib, "Discord_ActivityAssets_SetSmallText"));
    LOAD(Timestamps_Init, "Discord_ActivityTimestamps_Init");
    LOAD(Timestamps_Drop, "Discord_ActivityTimestamps_Drop");
    LOAD(Timestamps_SetStart, "Discord_ActivityTimestamps_SetStart");
    LOAD(Timestamps_SetEnd, "Discord_ActivityTimestamps_SetEnd");
#undef LOAD

    g_api_loaded = true;
    return true;
}

static void worker_loop() {
    if (!load_discord_api()) {
        emit_to_kotlin("error", "Discord Social SDK library not loaded.", "");
        return;
    }
    g_api.Client_Init(&g_client);
    g_api.Client_SetStatusChangedCallback(&g_client, on_status, nullptr, nullptr);
    g_api.Client_SetTokenExpirationCallback(&g_client, on_expired, nullptr, nullptr);

    while (true) {
        std::queue<Command> local;
        {
            std::unique_lock<std::mutex> lk(g_mtx);
            int st = g_status.load();
            if (g_cmds.empty()) {
                if (st == 0 && !g_ready && g_access.empty()) {
                    g_cv.wait(lk, [] { return !g_cmds.empty(); });
                } else {
                    auto ms = (st == 1) ? 80 : 500;
                    g_cv.wait_for(lk, std::chrono::milliseconds(ms), [] { return !g_cmds.empty(); });
                }
            }
            std::swap(local, g_cmds);
        }

        while (!local.empty()) {
            auto cmd = std::move(local.front());
            local.pop();
            switch (cmd.type) {
                case Command::Authorize: {
                    g_app_id = cmd.appId;
                    g_status.store(1);
                    emit_to_kotlin("status", "1", "");
                    g_api.Client_SetApplicationId(&g_client, cmd.appId);
                    Opaque verifier{nullptr}, challenge{nullptr}, args{nullptr};
                    g_api.Client_CreateAuthorizationCodeVerifier(&g_client, &verifier);
                    DiscordString vs{nullptr, 0};
                    g_api.Verifier_Verifier(&verifier, &vs);
                    g_verifier = from_dstr(vs);
                    g_api.Verifier_Challenge(&verifier, &challenge);
                    DiscordString scopes{nullptr, 0};
                    g_api.Client_GetDefaultPresenceScopes(&scopes);
                    g_api.AuthArgs_Init(&args);
                    g_api.AuthArgs_SetClientId(&args, cmd.appId);
                    g_api.AuthArgs_SetScopes(&args, scopes);
                    g_api.AuthArgs_SetCodeChallenge(&args, &challenge);
                    g_api.Client_Authorize(&g_client, &args, on_authorize, nullptr, nullptr);
                    g_api.AuthArgs_Drop(&args);
                    g_api.Challenge_Drop(&challenge);
                    g_api.Verifier_Drop(&verifier);
                    break;
                }
                case Command::Restore: {
                    g_app_id = cmd.appId;
                    g_access = cmd.access;
                    g_refresh = cmd.refresh;
                    g_status.store(1);
                    emit_to_kotlin("status", "1", "");
                    g_api.Client_SetApplicationId(&g_client, cmd.appId);
                    if (!g_access.empty()) {
                        g_api.Client_UpdateToken(&g_client, 1, to_dstr(g_access), on_update_token, nullptr, nullptr);
                    } else if (!g_refresh.empty()) {
                        g_api.Client_RefreshToken(&g_client, cmd.appId, to_dstr(g_refresh), on_token, nullptr, nullptr);
                    }
                    break;
                }
                case Command::Disconnect: {
                    g_ready = false;
                    g_status.store(0);
                    g_api.Client_ClearRichPresence(&g_client);
                    if (cmd.appId != 0 && !g_access.empty()) {
                        g_api.Client_RevokeToken(&g_client, cmd.appId, to_dstr(g_access), on_noop, nullptr, nullptr);
                    }
                    g_api.Client_Disconnect(&g_client);
                    g_access.clear();
                    g_refresh.clear();
                    emit_to_kotlin("disconnected", "", "");
                    break;
                }
                case Command::SetPresence: {
                    g_wanted = cmd.presence;
                    g_has_wanted = true;
                    if (g_ready) push_presence_now(g_wanted);
                    break;
                }
            }
        }

        g_api.RunCallbacks();
    }
}

static std::string j2s(JNIEnv* env, jstring js) {
    if (!js) return {};
    const char* p = env->GetStringUTFChars(js, nullptr);
    std::string out = p ? p : "";
    if (p) env->ReleaseStringUTFChars(js, p);
    return out;
}

extern "C" JNIEXPORT void JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordInit(JNIEnv* env, jobject thiz) {
    env->GetJavaVM(&g_vm);
    if (g_callback_obj) env->DeleteGlobalRef(g_callback_obj);
    g_callback_obj = env->NewGlobalRef(thiz);
    jclass cls = env->GetObjectClass(thiz);
    g_on_event_mid = env->GetMethodID(cls, "onDiscordEvent", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V");
    if (!g_started) {
        g_started = true;
        std::thread(worker_loop).detach();
    }
}

extern "C" JNIEXPORT void JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordAuthorize(JNIEnv*, jobject, jlong appId) {
    { std::lock_guard<std::mutex> lk(g_mtx); g_cmds.push(Command{Command::Authorize, static_cast<uint64_t>(appId)}); }
    g_cv.notify_one();
}

extern "C" JNIEXPORT void JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordRestore(JNIEnv* env, jobject, jlong appId, jstring access, jstring refresh) {
    { std::lock_guard<std::mutex> lk(g_mtx); g_cmds.push(Command{Command::Restore, static_cast<uint64_t>(appId), j2s(env, access), j2s(env, refresh)}); }
    g_cv.notify_one();
}

extern "C" JNIEXPORT void JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordDisconnect(JNIEnv*, jobject, jlong appId) {
    { std::lock_guard<std::mutex> lk(g_mtx); g_cmds.push(Command{Command::Disconnect, static_cast<uint64_t>(appId)}); }
    g_cv.notify_one();
}

extern "C" JNIEXPORT void JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordPresence(
    JNIEnv* env, jobject, jboolean clear, jstring title, jstring artist, jstring album, jstring cover, jstring smallImage, jstring smallText, jlong startMs, jlong endMs, jint kind) {
    Command c;
    c.type = Command::SetPresence;
    c.presence.clear = (clear == JNI_TRUE);
    c.presence.title = j2s(env, title);
    c.presence.artist = j2s(env, artist);
    c.presence.album = j2s(env, album);
    c.presence.coverUrl = j2s(env, cover);
    c.presence.smallImageUrl = j2s(env, smallImage);
    c.presence.smallText = j2s(env, smallText);
    c.presence.startMs = static_cast<int64_t>(startMs);
    c.presence.endMs = static_cast<int64_t>(endMs);
    c.presence.kind = static_cast<int32_t>(kind);
    { std::lock_guard<std::mutex> lk(g_mtx); g_cmds.push(std::move(c)); }
    g_cv.notify_one();
}

extern "C" JNIEXPORT jint JNICALL
Java_com_cxshcolu_cadenza_1mobile_MainActivity_nativeDiscordStatus(JNIEnv*, jobject) {
    return g_status.load();
}
