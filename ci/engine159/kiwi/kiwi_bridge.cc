// Copyright 2027 Kiwi Browser Reborn contributors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include <string>

#include "base/android/jni_string.h"
#include "base/functional/callback.h"
#include "base/strings/string_util.h"
#include "base/values.h"
#include "components/sessions/content/session_tab_helper.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_util.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_urls.h"
#include "extensions/common/manifest.h"
#include "kiwi/isolated_worlds.h"
#include "kiwi/page_preferences.h"
#include "url/gurl.h"
#include "url/origin.h"

// Must follow the WebContents and string JNI type conversions.
#include "kiwi/kiwi_page_jni/KiwiPage_jni.h"

namespace kiwi {
namespace {

content::RenderFrameHost* WebFrame(content::WebContents* tab) {
  if (!tab || tab->IsBeingDestroyed()) {
    return nullptr;
  }
  auto* frame = tab->GetPrimaryMainFrame();
  if (!frame || !frame->IsActive() || !frame->IsRenderFrameLive() ||
      frame->IsErrorDocument() ||
      !frame->GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      frame->GetLastCommittedOrigin().opaque()) {
    return nullptr;
  }
  return frame;
}

}  // namespace

// Keep the record and field separators used by Kiwi's existing menu.
static std::string JNI_KiwiPage_ListActions(JNIEnv*, content::WebContents* tab) {
  if (!tab || tab->IsBeingDestroyed()) {
    return {};
  }
  auto* context = tab->GetBrowserContext();
  auto* registry = extensions::ExtensionRegistry::Get(context);
  auto* actions = extensions::ExtensionActionManager::Get(context);
  auto session = sessions::SessionTabHelper::IdForTab(tab);
  if (!registry || !actions || !session.is_valid()) {
    return {};
  }

  std::string result;
  for (const auto& extension : registry->enabled_extensions()) {
    if (extensions::Manifest::IsComponentLocation(extension->location()) ||
        (context->IsOffTheRecord() &&
         !extensions::util::IsIncognitoEnabled(extension->id(), context))) {
      continue;
    }
    auto* action = actions->GetExtensionAction(*extension);
    if (!action || !action->GetIsVisible(session.id())) {
      continue;
    }
    std::string name;
    base::RemoveChars(extension->name(), "\x1e\x1f", &name);
    if (!result.empty()) {
      result += '\x1f';
    }
    result += name.empty() ? extension->id() : name;
    result += '\x1e';
    result += extension->id();
  }
  return result;
}

static void JNI_KiwiPage_ApplyPagePreferences(JNIEnv*,
                                               content::WebContents* tab,
                                               bool rewrap,
                                               bool avoid_amp) {
  auto* frame = WebFrame(tab);
  if (!frame) {
    return;
  }
  std::u16string script(kPagePreferences);
  script += rewrap ? u"(true," : u"(false,";
  script += avoid_amp ? u"true);" : u"false);";
  frame->ExecuteJavaScriptInIsolatedWorld(
      script, content::RenderFrameHost::JavaScriptResultCallback(), kPageWorld);
}

// This entry point is called only for an explicit custom toolbar action.
static bool JNI_KiwiPage_RunUserAction(JNIEnv*,
                                       content::WebContents* tab,
                                       const std::u16string& script) {
  auto* frame = WebFrame(tab);
  if (!frame || tab->GetVisibility() != content::Visibility::VISIBLE ||
      extension_urls::IsWebstoreOrigin(frame->GetLastCommittedOrigin()) ||
      script.empty() || script.size() > 65536) {
    return false;
  }
  frame->ExecuteJavaScriptInIsolatedWorld(
      script, content::RenderFrameHost::JavaScriptResultCallback(), kActionWorld);
  return true;
}

}  // namespace kiwi

DEFINE_JNI(KiwiPage)
