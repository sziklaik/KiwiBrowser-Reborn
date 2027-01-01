// Copyright 2026 The Kiwi Browser Reborn Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Android bindings for the extension actions in Kiwi's overflow menu.

#include <string>

#include "base/android/jni_string.h"
#include "base/android/scoped_java_ref.h"
#include "base/callback.h"
#include "base/strings/string_util.h"
#include "base/values.h"
#include "chrome/android/chrome_jni_headers/AppMenuBridge_jni.h"
#include "chrome/browser/extensions/extension_action_runner.h"
#include "chrome/browser/extensions/extension_tab_util.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_android.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "components/prefs/pref_service.h"
#include "components/proxy_config/proxy_config_pref_names.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_urls.h"
#include "extensions/common/manifest.h"
#include "url/gurl.h"
#include "url/origin.h"

using base::android::ConvertJavaStringToUTF8;
using base::android::ConvertUTF8ToJavaString;
using base::android::JavaParamRef;
using base::android::ScopedJavaLocalRef;
using content::WebContents;

static Profile *TabProfile(WebContents *tab) {
  if (!tab || tab->IsBeingDestroyed())
    return nullptr;
  return Profile::FromBrowserContext(tab->GetBrowserContext());
}

static extensions::ExtensionAction *
GetAction(Profile *profile, const extensions::Extension &extension) {
  if (extensions::Manifest::IsComponentLocation(extension.location()) ||
      (profile->IsOffTheRecord() &&
       !extensions::util::IsIncognitoEnabled(extension.id(), profile))) {
    return nullptr;
  }
  auto *actions = extensions::ExtensionActionManager::Get(profile);
  return actions ? actions->GetExtensionAction(extension) : nullptr;
}

static bool HasUserProxy(Profile *profile) {
  if (!profile)
    return false;
  const auto *pref =
      profile->GetPrefs()->FindPreference(proxy_config::prefs::kProxy);
  return pref && pref->IsUserControlled();
}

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
JNI_AppMenuBridge_RunAction(JNIEnv *env, const JavaParamRef<jobject> &jtab,
                            const JavaParamRef<jstring> &jid) {
  WebContents *tab = WebContents::FromJavaWebContents(jtab);
  auto *profile = TabProfile(tab);
  const auto *registry =
      profile ? extensions::ExtensionRegistry::Get(profile) : nullptr;
  const std::string id = ConvertJavaStringToUTF8(env, jid);
  const auto *extension =
      registry ? registry->enabled_extensions().GetByID(id) : nullptr;
  auto *action = extension ? GetAction(profile, *extension) : nullptr;
  if (!action)
    return ConvertUTF8ToJavaString(env, "");
  auto *runner = extensions::ExtensionActionRunner::GetForWebContents(tab);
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

// A URL in the omnibox can refer to a pending navigation. Use the committed
// primary main frame, never a subframe, a WebUI, or an extension document.
static content::RenderFrameHost *KiwiWebFrame(WebContents *tab) {
  if (!tab || tab->IsBeingDestroyed())
    return nullptr;
  auto *frame = tab->GetPrimaryMainFrame();
  if (!frame || !frame->IsActive() || !frame->IsRenderFrameLive() ||
      !frame->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      frame->GetLastCommittedOrigin().opaque()) {
    return nullptr;
  }
  return frame;
}

// Only the explicit toolbar click calls this entry point. User code is never
// passed to the automatic page preferences below.
static jboolean JNI_AppMenuBridge_RunUserAction(
    JNIEnv *env, const JavaParamRef<jobject> &jtab,
    const JavaParamRef<jstring> &jscript) {
  auto *tab = WebContents::FromJavaWebContents(jtab);
  auto *frame = KiwiWebFrame(tab);
  if (!frame || tab->GetVisibility() != content::Visibility::VISIBLE ||
      extension_urls::IsWebstoreOrigin(frame->GetLastCommittedOrigin()))
    return false;
  auto script = base::android::ConvertJavaStringToUTF16(env, jscript);
  if (script.empty() || script.size() > 65536)
    return false;
  frame->ExecuteJavaScriptInIsolatedWorld(
      script, content::RenderFrameHost::JavaScriptResultCallback(),
      ISOLATED_WORLD_ID_KIWI_ACTION);
  return true;
}

static void JNI_AppMenuBridge_ApplyPagePreferences(
    JNIEnv *env, const JavaParamRef<jobject> &jtab, jboolean rewrap,
    jboolean avoid_amp) {
  auto *frame = KiwiWebFrame(WebContents::FromJavaWebContents(jtab));
  if (!frame)
    return;
  // Reuse the isolated world's state across tab selections and app resumes.
  // Never inject a URL, a preference string, or page text into this source.
  std::u16string js = uR"JS(
((rewrap, avoidAmp) => {
  const root = document.documentElement;
  if (!root || !(document instanceof HTMLDocument) || window !== top) return;
  const host = location.hostname;
  if (host === 'chromewebstore.google.com' ||
      (host === 'chrome.google.com' && /^\/webstore(\/|$)/.test(location.pathname))) {
    let meta = document.querySelector('meta[name="viewport" i]');
    if (!meta && document.head) {
      meta = document.createElement('meta');
      meta.name = 'viewport';
      document.head.appendChild(meta);
    }
    if (meta && meta.content !== 'width=1024') meta.content = 'width=1024';
    return;
  }

  // Prefer an article's canonical URL only on an identified AMP document.
  // Search results can appear after page load. Handle the activated anchor
  // without scanning the whole document on every DOM change.
  const site = h => h.replace(/^(?:www|amp|m)\./, '');
  const cachedHost = url => {
    let path;
    if (url.hostname.endsWith('.cdn.ampproject.org')) {
      path = url.pathname.match(/^\/c\/(?:s\/)?([^/]+)\//);
    } else if (url.hostname === 'www.google.com' || url.hostname === 'www.bing-amp.com') {
      path = url.pathname.match(/^\/amp\/(?:s\/)?([^/]+)\//);
    }
    return path && path[1];
  };
  const samePublisher = (from, to) => {
    if (to.username || to.password) return false;
    if (to.protocol !== 'https:' &&
        !(from.protocol === 'http:' && to.protocol === 'http:')) return false;
    const cached = cachedHost(from);
    if (cached) return cached === to.host && to.protocol === 'https:';
    return site(from.hostname) === site(to.hostname) && from.port === to.port;
  };
  if (avoidAmp && !window.kiwiAmpLink && /(^|\.)google\.com$/.test(host)) {
    window.kiwiAmpLink = event => {
      if (!event.isTrusted) return;
      const link = event.target.closest && event.target.closest('a[data-amp-cur]');
      if (!link || !link.href) return;
      try {
        const original = new URL(link.href);
        const direct = new URL(link.getAttribute('data-amp-cur'));
        if (!samePublisher(original, direct)) return;
        link.href = direct.href;
        link.removeAttribute('data-amp-cur');
        link.removeAttribute('data-amp');
      } catch (_) { /* Keep the original result. */ }
    };
    document.addEventListener('click', window.kiwiAmpLink, true);
  } else if (!avoidAmp && window.kiwiAmpLink) {
    document.removeEventListener('click', window.kiwiAmpLink, true);
    delete window.kiwiAmpLink;
  }
  if (avoidAmp && !window.kiwiRedirected &&
      (root.hasAttribute('amp') || root.hasAttribute('\u26a1') ||
       document.querySelector('style[amp-boilerplate]') || cachedHost(location))) {
    const link = document.querySelector('link[rel~="canonical" i][href]');
    const nav = performance.getEntriesByType('navigation')[0];
    if (link && nav && nav.type !== 'back_forward' && !nav.redirectCount) {
      try {
        const url = new URL(link.href);
        const here = new URL(location.href);
        if (samePublisher(here, url) &&
            url.origin + url.pathname + url.search !== here.origin + here.pathname + here.search &&
            document.referrer !== here.href && document.referrer !== url.href) {
          window.kiwiRedirected = true;
          if (!url.hash) url.hash = here.hash;
          location.replace(url.href);
          return;
        }
      } catch (_) { /* Malformed canonical URL. Leave the AMP document alone. */ }
    }
  }

  const vv = window.visualViewport;
  if (!rewrap || !vv) {
    if (window.kiwiStopRewrap) window.kiwiStopRewrap();
    return;
  }
  if (window.kiwiStopRewrap) return;
  let task = 0;
  let saved;
  const style = root.style;
  const props = ['max-width', 'overflow-wrap', 'translate'];
  function restore() {
    if (!saved) return;
    for (const [name, value, priority] of saved) {
      if (value) style.setProperty(name, value, priority);
      else style.removeProperty(name);
    }
    saved = null;
  }
  function update() {
    task = 0;
    const width = Math.floor(vv.width);
    if (vv.scale <= 1.01 || width <= 0 || width >= window.innerWidth) {
      restore();
      return;
    }
    if (!saved) saved = props.map(p => [p, style.getPropertyValue(p), style.getPropertyPriority(p)]);
    const values = [width + 'px', 'anywhere', Math.round(vv.offsetLeft) + 'px'];
    props.forEach((p, i) => {
      if (style.getPropertyValue(p) !== values[i]) style.setProperty(p, values[i], 'important');
    });
  }
  function schedule() {
    if (!task) task = requestAnimationFrame(update);
  }
  vv.addEventListener('resize', schedule);
  vv.addEventListener('scroll', schedule);
  window.kiwiStopRewrap = () => {
    vv.removeEventListener('resize', schedule);
    vv.removeEventListener('scroll', schedule);
    if (task) cancelAnimationFrame(task);
    restore();
    delete window.kiwiStopRewrap;
  };
  update();
}))JS";
  js += rewrap ? u"(true," : u"(false,";
  js += avoid_amp ? u"true);" : u"false);";
  frame->ExecuteJavaScriptInIsolatedWorld(
      js, content::RenderFrameHost::JavaScriptResultCallback(),
      ISOLATED_WORLD_ID_KIWI_PAGE);
}
