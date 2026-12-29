// Copyright 2026 The Kiwi Browser Reborn Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_TABS_H_
#define CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_TABS_H_

#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/android/tab_model/tab_model.h"
#include "chrome/browser/ui/android/tab_model/tab_model_list.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"

namespace extensions::android_tabs {

// Custom tabs, WebAPKs and other app-owned activities are not browser windows.
// The caller supplies Chrome's per-extension incognito authorization.
inline bool CanAccess(TabModel* model, Profile* profile, bool include_incognito) {
  if (!model || !profile ||
      model->activity_type() != chrome::android::ActivityType::kTabbed)
    return false;
  Profile* owner = model->GetProfile();
  if (!owner)
    return false;
  return owner == profile ||
         (include_incognito && !profile->IsOffTheRecord() &&
          owner == profile->GetPrimaryOTRProfile(/*create_if_needed=*/false));
}

inline content::WebContents* At(TabModel* model, int index) {
  if (!model || index < 0 || index >= model->GetTabCount())
    return nullptr;
  auto* tab = model->GetWebContentsAt(index);
  if (!tab || tab->IsBeingDestroyed() ||
      tab->GetBrowserContext() != model->GetProfile())
    return nullptr;
  return tab;
}

inline content::WebContents* Active(TabModel* model) {
  return model ? At(model, model->GetActiveIndex()) : nullptr;
}

inline TabModel* Find(const content::WebContents* tab,
                      int* index,
                      int known_index = -1) {
  if (!tab)
    return nullptr;
  // A query already knows each tab's index. Validate the hint to avoid
  // rescanning every preceding tab in a large window.
  if (known_index >= 0) {
    for (auto* model : TabModelList::models()) {
      if (model && model->activity_type() == chrome::android::ActivityType::kTabbed &&
          At(model, known_index) == tab) {
        if (index)
          *index = known_index;
        return model;
      }
    }
  }
  for (auto* model : TabModelList::models()) {
    if (!model || model->activity_type() != chrome::android::ActivityType::kTabbed)
      continue;
    for (int i = 0; i < model->GetTabCount(); ++i) {
      if (At(model, i) == tab) {
        if (index)
          *index = i;
        return model;
      }
    }
  }
  return nullptr;
}

// A background page has no tab of its own. In split screen, prefer a focused
// browser window and decline to guess if several candidates remain.
inline TabModel* Current(Profile* profile,
                         bool include_incognito,
                         content::WebContents* sender) {
  if (!profile || (sender && sender->IsBeingDestroyed()))
    return nullptr;
  auto* owner = Find(sender, nullptr);
  if (owner)
    return CanAccess(owner, profile, include_incognito) ? owner : nullptr;
  if (sender) {
    // A background page can be outside the tab list. A foreign activity or
    // profile is never a reason to redirect the request to another window.
    if (sender->GetBrowserContext() != profile)
      return nullptr;
    for (auto* model : TabModelList::models()) {
      if (!model || model->activity_type() == chrome::android::ActivityType::kTabbed)
        continue;
      for (int i = 0; i < model->GetTabCount(); ++i) {
        if (model->GetWebContentsAt(i) == sender)
          return nullptr;
      }
    }
  }
  TabModel* visible = nullptr;
  TabModel* focused = nullptr;
  int visible_count = 0;
  for (auto* model : TabModelList::models()) {
    if (!CanAccess(model, profile, include_incognito) || !model->IsActiveModel())
      continue;
    auto* tab = Active(model);
    if (!tab || tab->GetVisibility() != content::Visibility::VISIBLE)
      continue;
    visible = model;
    ++visible_count;
    auto* view = tab->GetRenderWidgetHostView();
    if (view && view->HasFocus()) {
      if (focused)
        return nullptr;
      focused = model;
    }
  }
  return focused ? focused : (visible_count == 1 ? visible : nullptr);
}

inline TabModel* ById(Profile* profile, bool include_incognito, int window_id) {
  for (auto* model : TabModelList::models()) {
    if (CanAccess(model, profile, include_incognito) &&
        model->GetSessionId().id() == window_id)
      return model;
  }
  return nullptr;
}

}  // namespace extensions::android_tabs

#endif  // CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_TABS_H_
