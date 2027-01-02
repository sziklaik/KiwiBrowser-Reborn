// Copyright 2019 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.tasks.tab_management;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.AnimatorSet;
import android.animation.ObjectAnimator;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Path;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.ShapeDrawable;
import android.graphics.drawable.shapes.PathShape;
import android.util.AttributeSet;
import android.util.TypedValue;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.TextView;

import androidx.annotation.IntDef;
import androidx.annotation.VisibleForTesting;

import org.chromium.chrome.tab_ui.R;
import org.chromium.ui.widget.ViewLookupCachingFrameLayout;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.ref.WeakReference;

/**
 * A view used in the grid tab switcher recycler view that caches commonly used views and handles
 * button setup and animation.
 */
public class ClosableTabGridView extends ViewLookupCachingFrameLayout {
    static final int PAGE_HEADER_DP = 46;
    static final int PAGE_FRAME_DP = 4;
    static final int PAGE_EDGE_DP = 3;
    private static final long RESTORE_ANIMATION_DURATION_MS = 50;
    private static final float ZOOM_IN_SCALE = 0.8f;
    @IntDef({AnimationStatus.SELECTED_CARD_ZOOM_IN, AnimationStatus.SELECTED_CARD_ZOOM_OUT,
            AnimationStatus.HOVERED_CARD_ZOOM_IN, AnimationStatus.HOVERED_CARD_ZOOM_OUT,
            AnimationStatus.CARD_RESTORE})
    @Retention(RetentionPolicy.SOURCE)
    public @interface AnimationStatus {
        int CARD_RESTORE = 0;
        int SELECTED_CARD_ZOOM_OUT = 1;
        int SELECTED_CARD_ZOOM_IN = 2;
        int HOVERED_CARD_ZOOM_OUT = 3;
        int HOVERED_CARD_ZOOM_IN = 4;
        int NUM_ENTRIES = 5;
    }

    private static WeakReference<Bitmap> sCloseButtonBitmapWeakRef;
    private boolean mIsAnimating;

    /** Default XML constructor. */
    public ClosableTabGridView(Context context, AttributeSet atts) {
        super(context, atts);
    }

    @Override
    protected void onFinishInflate() {
        super.onFinishInflate();

        ImageView actionButton = (ImageView) fastFindViewById(R.id.action_button);

        if (sCloseButtonBitmapWeakRef == null || sCloseButtonBitmapWeakRef.get() == null) {
            int closeButtonSize =
                    (int) getResources().getDimension(R.dimen.tab_grid_close_button_size);
            Bitmap bitmap = BitmapFactory.decodeResource(getResources(), R.drawable.btn_close);
            sCloseButtonBitmapWeakRef = new WeakReference<>(
                    Bitmap.createScaledBitmap(bitmap, closeButtonSize, closeButtonSize, true));
            bitmap.recycle();
        }
        actionButton.setImageBitmap(sCloseButtonBitmapWeakRef.get());
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    // Work in the existing card layout so click, swipe, accessibility and
    // incognito state continue to use the same tab model as the grid.
    void preparePage(boolean horizontal) {
        int inset = dp(PAGE_FRAME_DP);
        int edge = dp(PAGE_EDGE_DP);
        int header = dp(PAGE_HEADER_DP);
        for (int id : new int[] {R.id.card_view, R.id.background_view}) {
            View frame = fastFindViewById(id);
            frame.setBackground(new GradientDrawable());
            ((ViewGroup.MarginLayoutParams) frame.getLayoutParams())
                    .setMargins(inset, 0, inset, 0);
        }

        ImageView icon = (ImageView) fastFindViewById(R.id.tab_favicon);
        icon.setAdjustViewBounds(false);
        icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
        icon.getLayoutParams().height = header;
        icon.getLayoutParams().width = dp(36);
        icon.setPaddingRelative(dp(12), dp(15), dp(8), dp(15));

        TextView title = (TextView) fastFindViewById(R.id.tab_title);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        title.setTypeface(android.graphics.Typeface.DEFAULT);
        title.setMinHeight(header);
        ((ViewGroup.MarginLayoutParams) title.getLayoutParams()).setMarginEnd(dp(44));

        TabGridThumbnailView preview = (TabGridThumbnailView) fastFindViewById(R.id.tab_thumbnail);
        preview.usePagePreview();
        ((ViewGroup.MarginLayoutParams) preview.getLayoutParams()).setMargins(edge, 0, edge, edge);
        fastFindViewById(R.id.divider_view).setVisibility(GONE);

        // A 16 dp circular glyph centered in a 48 dp touch target.
        ImageView close = (ImageView) fastFindViewById(R.id.action_button);
        ((ViewGroup.MarginLayoutParams) close.getLayoutParams()).setMargins(0, 0, 0, 0);
        close.getLayoutParams().width = dp(48);
        close.getLayoutParams().height = dp(48);
        close.setScaleType(ImageView.ScaleType.CENTER);
        close.setImageDrawable(pageCloseIcon());
        if (horizontal) getLayoutParams().height = ViewGroup.LayoutParams.MATCH_PARENT;
    }

    private ShapeDrawable pageCloseIcon() {
        Path path = new Path();
        path.setFillType(Path.FillType.EVEN_ODD);
        path.addCircle(8f, 8f, 8f, Path.Direction.CW);
        path.moveTo(4f, 5.2f);
        path.lineTo(5.2f, 4f);
        path.lineTo(8f, 6.8f);
        path.lineTo(10.8f, 4f);
        path.lineTo(12f, 5.2f);
        path.lineTo(9.2f, 8f);
        path.lineTo(12f, 10.8f);
        path.lineTo(10.8f, 12f);
        path.lineTo(8f, 9.2f);
        path.lineTo(5.2f, 12f);
        path.lineTo(4f, 10.8f);
        path.lineTo(6.8f, 8f);
        path.close();
        ShapeDrawable glyph = new ShapeDrawable(new PathShape(path, 16f, 16f));
        glyph.setIntrinsicWidth(dp(16));
        glyph.setIntrinsicHeight(dp(16));
        glyph.getPaint().setAntiAlias(true);
        return glyph;
    }

    /**
     * Play the zoom-in and zoom-out animations for tab grid card.
     * @param status      The target animation status in {@link AnimationStatus}.
     */
    void scaleTabGridCardView(@AnimationStatus int status) {
        assert status < AnimationStatus.NUM_ENTRIES;

        final View backgroundView = fastFindViewById(R.id.background_view);
        final View contentView = fastFindViewById(R.id.content_view);
        boolean isZoomIn = status == AnimationStatus.SELECTED_CARD_ZOOM_IN
                || status == AnimationStatus.HOVERED_CARD_ZOOM_IN;
        boolean isHovered = status == AnimationStatus.HOVERED_CARD_ZOOM_IN
                || status == AnimationStatus.HOVERED_CARD_ZOOM_OUT;
        boolean isRestore = status == AnimationStatus.CARD_RESTORE;
        long duration = isRestore ? RESTORE_ANIMATION_DURATION_MS
                                  : TabListRecyclerView.BASE_ANIMATION_DURATION_MS;
        float scale = isZoomIn ? ZOOM_IN_SCALE : 1f;
        View animateView = isHovered ? contentView : this;

        if (status == AnimationStatus.HOVERED_CARD_ZOOM_IN) {
            backgroundView.setVisibility(View.VISIBLE);
        }

        AnimatorSet scaleAnimator = new AnimatorSet();
        scaleAnimator.addListener(new AnimatorListenerAdapter() {
            @Override
            public void onAnimationEnd(Animator animation) {
                if (!isZoomIn) {
                    backgroundView.setVisibility(View.GONE);
                }
                mIsAnimating = false;
            }
        });

        ObjectAnimator scaleX = ObjectAnimator.ofFloat(animateView, View.SCALE_X, scale);
        ObjectAnimator scaleY = ObjectAnimator.ofFloat(animateView, View.SCALE_Y, scale);
        scaleX.setDuration(duration);
        scaleY.setDuration(duration);
        scaleAnimator.play(scaleX).with(scaleY);
        mIsAnimating = true;
        scaleAnimator.start();
    }

    @VisibleForTesting
    boolean getIsAnimatingForTesting() {
        return mIsAnimating;
    }
}
