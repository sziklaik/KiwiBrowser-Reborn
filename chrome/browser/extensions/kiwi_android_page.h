// Copyright 2026 The Kiwi Browser Reborn Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_PAGE_H_
#define CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_PAGE_H_

#include "chrome/browser/extensions/extension_tab_util.h"
#include "chrome/browser/extensions/kiwi_android_tabs.h"
#include "chrome/browser/ui/android/tab_model/tab_model_jni_bridge.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_manager.h"
#include "extensions/browser/extension_function.h"
#include "extensions/common/extension.h"

namespace extensions::android_tabs {

// A Kiwi action popup occupies a tab. Only that popup may treat the page
// that opened it as active. Do not change window focus or captureVisibleTab.
inline int ActivePageIndex(ExtensionFunction* function, TabModel* model) {
  if (!model)
    return -1;
  const int index = model->GetActiveIndex();
  auto* sender = android_tabs::At(model, index);
  const Extension* extension = function->extension();
  if (!extension || !sender || sender != function->GetSenderWebContents())
    return index;
  const GURL& url = sender->GetLastCommittedURL();
  if (!url.SchemeIs("chrome-extension") || url.host() != extension->id())
    return index;
  int previous = TabModelJniBridge::GetLastNonExtensionActiveIndex(model);
  auto* page = android_tabs::At(model, previous);
  if (!page || page == sender)
    return index;
  auto* actions = ExtensionActionManager::Get(model->GetProfile());
  auto* action = actions ? actions->GetExtensionAction(*extension) : nullptr;
  if (!action || !action->GetPopupUrl(ExtensionTabUtil::GetTabId(page))
                      .EqualsIgnoringRef(url))
    return index;
  return previous;
}

inline content::WebContents* CurrentPage(ExtensionFunction* function) {
  auto* profile = Profile::FromBrowserContext(function->browser_context());
  auto* model = Current(profile, function->include_incognito_information(),
                        function->GetSenderWebContents());
  return At(model, ActivePageIndex(function, model));
}

}  // namespace extensions::android_tabs

#endif  // CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_PAGE_H_
