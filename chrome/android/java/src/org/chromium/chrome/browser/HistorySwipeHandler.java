// Copyright 2015 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser;

import androidx.annotation.Nullable;

import org.chromium.base.ContextUtils;
import org.chromium.chrome.browser.gesturenav.HistoryNavigationCoordinator;
import org.chromium.chrome.browser.tab.Tab;
import org.chromium.chrome.browser.tab.TabWebContentsUserData;
import org.chromium.content_public.browser.WebContents;
import org.chromium.ui.OverscrollAction;
import org.chromium.ui.OverscrollRefreshHandler;

/** Routes horizontal edge gestures to the active tab's history coordinator. */
public final class HistorySwipeHandler extends TabWebContentsUserData
        implements OverscrollRefreshHandler {
    private final Tab mTab;
    private @Nullable HistoryNavigationCoordinator mCoordinator;
    private boolean mNavigating;

    public static HistorySwipeHandler from(Tab tab) {
        HistorySwipeHandler handler = tab.getUserDataHost().getUserData(HistorySwipeHandler.class);
        if (handler == null) {
            handler = tab.getUserDataHost().setUserData(
                    HistorySwipeHandler.class, new HistorySwipeHandler(tab));
        }
        return handler;
    }

    private HistorySwipeHandler(Tab tab) {
        super(tab);
        mTab = tab;
    }

    public void setNavigationCoordinator(@Nullable HistoryNavigationCoordinator coordinator) {
        if (mCoordinator != coordinator) reset();
        mCoordinator = coordinator;
    }

    @Override
    public void initWebContents(WebContents webContents) {
        webContents.setOverscrollRefreshHandler(this);
    }

    @Override
    public void cleanupWebContents(WebContents webContents) {
        reset();
    }

    @Override
    protected void destroyInternal() {
        mCoordinator = null;
    }

    @Override
    public boolean start(
            @OverscrollAction int type, float startX, float startY, boolean navigateForward) {
        if (type != OverscrollAction.HISTORY_NAVIGATION || mCoordinator == null
                || !ContextUtils.getAppSharedPreferences().getBoolean(
                        "side_swipe_mode_enabled", true)) {
            return false;
        }
        mCoordinator.startGesture();
        mNavigating = mCoordinator.triggerUi(navigateForward, startX, startY)
                || (navigateForward && !mTab.canGoForward());
        return mNavigating;
    }

    @Override
    public void pull(float xDelta, float yDelta) {
        if (mNavigating && mCoordinator != null) mCoordinator.pull(xDelta);
    }

    @Override
    public void release(boolean allowNavigation) {
        if (mNavigating && mCoordinator != null) {
            mNavigating = false;
            mCoordinator.release(allowNavigation);
        }
    }

    @Override
    public void reset() {
        if (mNavigating && mCoordinator != null) mCoordinator.reset();
        mNavigating = false;
    }

    @Override
    public void setEnabled(boolean enabled) {
        if (!enabled) reset();
    }
}
