// Copyright 2020 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.tasks.tab_management;

import android.content.Context;
import android.graphics.Matrix;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.ViewGroup;

import org.chromium.chrome.browser.tab.TabUtils;
import org.chromium.chrome.browser.tasks.ReturnToChromeUtil;
import org.chromium.components.browser_ui.widget.RoundedCornerImageView;

/**
 * A specialized {@link RoundedCornerImageView} that allows to set a width and height aspect ratio
 * to use when the image drawable is null or a {@link ColorDrawable}. The height is varied based on
 * the width and the aspect ratio. If TabUiFeatureUtilities.isLaunchPolishEnabled() is false, the
 * behavior of this Class is the same as the RoundedCornerImageView.
 */
public class TabGridThumbnailView extends RoundedCornerImageView {
    private boolean mPagePreview;

    public TabGridThumbnailView(Context context, AttributeSet attrs) {
        super(context, attrs);
    }

    void usePagePreview() {
        mPagePreview = true;
        setRoundedCorners(0, 0, 0, 0);
        setScaleType(ScaleType.MATRIX);
        setAdjustViewBounds(false);
        getLayoutParams().height = ViewGroup.LayoutParams.MATCH_PARENT;
    }

    boolean isPagePreview() {
        return mPagePreview;
    }

    // Keep the entire page width and the top edge of the document. Cached
    // thumbnails can arrive before layout or have a different orientation.
    void fitPageWidth() {
        Drawable image = getDrawable();
        int width = getWidth() - getPaddingLeft() - getPaddingRight();
        if (!mPagePreview || image == null || width <= 0 || image.getIntrinsicWidth() <= 0) return;
        float scale = (float) width / image.getIntrinsicWidth();
        Matrix matrix = new Matrix();
        matrix.setScale(scale, scale);
        setImageMatrix(matrix);
    }

    @Override
    protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
        super.onSizeChanged(width, height, oldWidth, oldHeight);
        fitPageWidth();
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        super.onMeasure(widthMeasureSpec, heightMeasureSpec);
        if (mPagePreview) return;

        int measuredWidth = getMeasuredWidth();
        int measureHeight = getMeasuredHeight();

        int expectedHeight =
                (int) (measuredWidth * 1.0 / TabUtils.getTabThumbnailAspectRatio(getContext()));
        if ((TabUiFeatureUtilities.isLaunchPolishEnabled()
                    || ReturnToChromeUtil.isStartSurfaceEnabled(getContext()))
                && isPlaceHolder()) {
            measureHeight = expectedHeight;
        }

        setMeasuredDimension(measuredWidth, measureHeight);
    }

    /** Return whether the image drawable is null or a {@link ColorDrawable}. */
    boolean isPlaceHolder() {
        return getDrawable() == null || (getDrawable() instanceof ColorDrawable);
    }

    /**
     * Set the thumbnail placeholder base on whether it is used for an incognito / selected tab.
     * @param isIncognito Whether the thumbnail is on an incognito tab.
     * @param isSelected Whether the thumbnail is on a selected tab.
     */
    void setColorThumbnailPlaceHolder(boolean isIncognito, boolean isSelected) {
        if (mPagePreview) {
            // The empty state and uncovered area under a cached thumbnail must
            // match the page frame, even when that page is selected.
            int color = TabUiThemeProvider.getPageColor(getContext(), isIncognito);
            setBackgroundColor(color);
            setImageDrawable(new ColorDrawable(color));
            return;
        }
        setImageDrawable(new ColorDrawable(TabUiThemeProvider.getMiniThumbnailPlaceHolderColor(
                getContext(), isIncognito, isSelected)));
    }

    /**
     * Adjust the thumbnail height according to tab ui features.
     */
    void maybeAdjustThumbnailHeight() {
        if (mPagePreview || TabUiFeatureUtilities.isLaunchPolishEnabled()) {
            return;
        }

        if (TabUiFeatureUtilities.isTabThumbnailAspectRatioNotOne()) {
            float expectedThumbnailAspectRatio = TabUtils.getTabThumbnailAspectRatio(getContext());
            int height = (int) (getWidth() * 1.0 / expectedThumbnailAspectRatio);
            setMinimumHeight(Math.min(getHeight(), height));
        } else {
            setMinimumHeight(getWidth());
        }
    }
}
