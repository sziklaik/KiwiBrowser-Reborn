// Copyright 2026 The Kiwi Browser Reborn Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Android bindings for the extension actions in Kiwi's overflow menu.

#include <string>

#include "base/android/jni_string.h"
#include "base/android/scoped_java_ref.h"
#include "base/strings/string_util.h"
#include "chrome/android/chrome_jni_headers/AppMenuBridge_jni.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_tab_util.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_android.h"
#include "components/prefs/pref_service.h"
#include "components/proxy_config/proxy_config_pref_names.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/manifest.h"
#include "url/gurl.h"

using base::android::ConvertJavaStringToUTF8;
using base::android::ConvertUTF8ToJavaString;
using base::android::JavaParamRef;
using base::android::ScopedJavaLocalRef;
using content::WebContents;

namespace {
Profile *TabProfile(WebContents *tab) {
  if (!tab || tab->IsBeingDestroyed())
    return nullptr;
  return Profile::FromBrowserContext(tab->GetBrowserContext());
}

extensions::ExtensionAction *GetAction(Profile *profile,
                                       const extensions::Extension &extension) {
  if (extensions::Manifest::IsComponentLocation(extension.location()) ||
      (profile->IsOffTheRecord() &&
       !extensions::util::IsIncognitoEnabled(extension.id(), profile))) {
    return nullptr;
  }
  auto *actions = extensions::ExtensionActionManager::Get(profile);
  return actions ? actions->GetExtensionAction(extension) : nullptr;
}

bool HasUserProxy(Profile *profile) {
  if (!profile)
    return false;
  const auto *pref =
      profile->GetPrefs()->FindPreference(proxy_config::prefs::kProxy);
  return pref && pref->IsUserControlled();
}
} // namespace

// Called by Kiwi's extension registrar as well as by the Android menu.
std::string AppMenuBridge_GetRunningExtensionsInternal(Profile *profile,
                                                       WebContents *tab) {
  if (!profile || profile != TabProfile(tab))
    return {};
  const auto *registry = extensions::ExtensionRegistry::Get(profile);
  if (!registry)
    return {};
  std::string result;
  const int tab_id = extensions::ExtensionTabUtil::GetTabId(tab);
  for (const auto &extension : registry->enabled_extensions()) {
    auto *action = GetAction(profile, *extension);
    if (!action || !action->GetIsVisible(tab_id))
      continue;
    std::string name;
    base::RemoveChars(extension->name(), "\x1e\x1f", &name);
    if (!result.empty())
      result += '\x1f';
    result += name.empty() ? extension->id() : name;
    result += '\x1e';
    result += extension->id();
  }
  return result;
}

static ScopedJavaLocalRef<jstring>
JNI_AppMenuBridge_ListActions(JNIEnv *env, const JavaParamRef<jobject> &jtab) {
  WebContents *tab = WebContents::FromJavaWebContents(jtab);
  return ConvertUTF8ToJavaString(
      env, AppMenuBridge_GetRunningExtensionsInternal(TabProfile(tab), tab));
}

static ScopedJavaLocalRef<jstring>
JNI_AppMenuBridge_RunAction(JNIEnv *env,
                            const JavaParamRef<jobject> &jtab,
                            const JavaParamRef<jstring> &jid) {
  WebContents *tab = WebContents::FromJavaWebContents(jtab);
  auto *profile = TabProfile(tab);
  const auto *registry =
      profile ? extensions::ExtensionRegistry::Get(profile) : nullptr;
  const std::string id = ConvertJavaStringToUTF8(env, jid);
  const auto *extension =
      registry ? registry->enabled_extensions().GetByID(id) : nullptr;
  auto *action = extension ? GetAction(profile, *extension) : nullptr;
  auto *runner =
      action ? extensions::ExtensionActionRunner::GetForWebContents(tab)
             : nullptr;
  if (runner) {
    const int tab_id = extensions::ExtensionTabUtil::GetTabId(tab);
    // Resolve the URL before dispatch, which may change the tab or extension.
    const GURL popup = action->GetPopupUrl(tab_id);
    if (action->GetIsVisible(tab_id) &&
        runner->RunAction(extension, /*grant_tab_permissions=*/true) ==
            extensions::ExtensionAction::ACTION_SHOW_POPUP &&
        popup.is_valid() && popup.SchemeIs("chrome-extension") &&
        popup.host() == id) {
      return ConvertUTF8ToJavaString(env, popup.spec());
    }
  }
  return ConvertUTF8ToJavaString(env, "");
}

static ScopedJavaLocalRef<jstring>
JNI_AppMenuBridge_LocalFrontend(JNIEnv *env,
                                const JavaParamRef<jobject> &jtab) {
  WebContents *tab = WebContents::FromJavaWebContents(jtab);
  if (TabProfile(tab)) {
    auto host = content::DevToolsAgentHost::GetOrCreateFor(tab);
    if (host) {
      const GURL url(host->GetFrontendURL());
      if (url.is_valid() && url.SchemeIs("devtools") &&
          url.host() == "devtools")
        return ConvertUTF8ToJavaString(env, url.spec());
    }
  }
  return ConvertUTF8ToJavaString(env, "");
}

static jboolean
JNI_AppMenuBridge_HasUserProxy(JNIEnv *env,
                               const JavaParamRef<jobject> &jprofile) {
  return HasUserProxy(ProfileAndroid::FromProfileAndroid(jprofile));
}

static void
JNI_AppMenuBridge_ClearUserProxy(JNIEnv *env,
                                 const JavaParamRef<jobject> &jprofile) {
  auto *profile = ProfileAndroid::FromProfileAndroid(jprofile);
  if (HasUserProxy(profile))
    profile->GetPrefs()->ClearPref(proxy_config::prefs::kProxy);
}
