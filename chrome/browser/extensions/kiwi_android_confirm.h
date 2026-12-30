// Copyright 2026 The Kiwi Browser Reborn Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#ifndef CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_CONFIRM_H_
#define CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_CONFIRM_H_

#include <string>
#include <utility>

#include "base/bind.h"
#include "base/callback_helpers.h"
#include "base/task/bind_post_task.h"
#include "base/task/single_thread_task_runner.h"
#include "base/threading/thread_task_runner_handle.h"
#include "components/javascript_dialogs/app_modal_dialog_manager.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"

namespace extensions {

// A request from a closing tab or a suppressed modal is never approval.
// Always finish asynchronously, even when the dialog manager refuses to
// show a dialog: management.uninstall is still constructing its delegate.
inline void ConfirmAndroidExtensionAction(content::WebContents* tab,
                                          const std::u16string& message,
                                          base::OnceCallback<void(bool)> done) {
  auto reply =
      base::BindPostTask(base::ThreadTaskRunnerHandle::Get(), std::move(done));
  if (!tab || tab->IsBeingDestroyed() || !tab->GetPrimaryMainFrame() ||
      !tab->GetTopLevelNativeWindow() ||
      tab->GetVisibility() != content::Visibility::VISIBLE) {
    std::move(reply).Run(false);
    return;
  }
  auto callbacks = base::SplitOnceCallback(std::move(reply));
  bool suppressed = false;
  javascript_dialogs::AppModalDialogManager::GetInstance()->RunJavaScriptDialog(
      tab, tab->GetPrimaryMainFrame(), content::JAVASCRIPT_DIALOG_TYPE_CONFIRM,
      message, std::u16string(),
      base::BindOnce(
          [](base::WeakPtr<content::WebContents> parent, GURL url,
             base::OnceCallback<void(bool)> callback, bool accepted,
             const std::u16string&) {
            std::move(callback).Run(
                accepted && parent && !parent->IsBeingDestroyed() &&
                parent->GetLastCommittedURL() == url &&
                parent->GetVisibility() == content::Visibility::VISIBLE);
          },
          tab->GetWeakPtr(), tab->GetLastCommittedURL(),
          std::move(callbacks.first)),
      &suppressed);
  if (suppressed)
    std::move(callbacks.second).Run(false);
}

}  // namespace extensions

#endif  // CHROME_BROWSER_EXTENSIONS_KIWI_ANDROID_CONFIRM_H_
