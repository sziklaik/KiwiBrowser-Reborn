// Copyright 2027 Kiwi Browser Reborn contributors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.kiwi;

import org.chromium.content_public.browser.LoadUrlParams;
import org.chromium.content_public.browser.NavigationController;
import org.chromium.content_public.browser.WebContents;
import org.chromium.ui.OverscrollAction;
import org.chromium.ui.OverscrollActivationStatus;
import org.chromium.ui.OverscrollRefreshHandler;
import org.chromium.ui.base.BackGestureEventSwipeEdge;
import org.chromium.url.GURL;

/** One attachment to a tab's live WebContents. The tab owns the profile and WebContents. */
public final class KiwiPage implements OverscrollRefreshHandler, AutoCloseable {
    /** Implemented by the Kiwi edge navigation UI. */
    public interface History {
        boolean begin(@BackGestureEventSwipeEdge int edge);

        void pull(float dx, float dy);

        void finish(@OverscrollActivationStatus int status);

        void cancel();
    }

    private final WebContents mContents;
    private final History mHistory;
    private boolean mActive;
    private boolean mEnabled = true;
    private boolean mClosed;

    public KiwiPage(WebContents contents, History history) {
        mContents = contents;
        mHistory = history;
        contents.setOverscrollRefreshHandler(this);
    }

    private WebContents contents() {
        if (mClosed || mContents.isDestroyed()) throw new IllegalStateException("Detached tab");
        return mContents;
    }

    public GURL visibleUrl() {
        return contents().getVisibleUrl();
    }

    public GURL committedUrl() {
        return contents().getLastCommittedUrl();
    }

    public String title() {
        return contents().getTitle();
    }

    public void load(LoadUrlParams params) {
        // Preserve the initiator, referrer, headers and transition from Kiwi.
        contents().getNavigationController().loadUrl(params);
    }

    public void stop() {
        contents().stop();
    }

    public void reload(boolean bypassCache) {
        NavigationController controller = contents().getNavigationController();
        if (bypassCache) {
            controller.reloadBypassingCache(true);
        } else {
            controller.reload(true);
        }
    }

    public boolean navigateHistory(boolean forward) {
        NavigationController controller = contents().getNavigationController();
        if (forward) {
            if (!controller.canGoForward()) return false;
            controller.goForward();
        } else {
            if (!controller.canGoBack()) return false;
            controller.goBack();
        }
        return true;
    }

    @Override
    public boolean start(@OverscrollAction int type, @BackGestureEventSwipeEdge int edge) {
        if (!mEnabled || mClosed || mContents.isDestroyed()
                || type != OverscrollAction.HISTORY_NAVIGATION) {
            return false;
        }
        reset();
        mActive = mHistory.begin(edge);
        return mActive;
    }

    @Override
    public void pull(float dx, float dy) {
        if (mActive) mHistory.pull(dx, dy);
    }

    @Override
    public void release(@OverscrollActivationStatus int status) {
        if (!mActive) return;
        mActive = false;
        if (status == OverscrollActivationStatus.RESET) {
            mHistory.cancel();
        } else {
            mHistory.finish(status);
        }
    }

    @Override
    public void reset() {
        if (!mActive) return;
        mActive = false;
        mHistory.cancel();
    }

    @Override
    public void setEnabled(boolean enabled) {
        mEnabled = enabled;
        if (!enabled) reset();
    }

    @Override
    public void close() {
        if (mClosed) return;
        mClosed = true;
        reset();
        if (!mContents.isDestroyed()) mContents.setOverscrollRefreshHandler(null);
    }
}
