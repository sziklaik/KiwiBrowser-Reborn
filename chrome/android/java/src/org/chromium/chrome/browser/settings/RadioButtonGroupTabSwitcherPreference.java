// Copyright 2020 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.settings;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.util.AttributeSet;
import android.widget.RadioGroup;
import androidx.preference.Preference;
import androidx.preference.PreferenceViewHolder;
import org.chromium.base.ContextUtils;
import org.chromium.chrome.R;
import org.chromium.components.browser_ui.widget.RadioButtonWithDescription;
import org.chromium.components.browser_ui.widget.RadioButtonWithDescriptionLayout;

/** All seven layouts use the same persistent names as the Kiwi tab switcher. */
public final class RadioButtonGroupTabSwitcherPreference extends Preference
        implements RadioGroup.OnCheckedChangeListener {
    private Activity mActivity;

    public RadioButtonGroupTabSwitcherPreference(Context context, AttributeSet attrs) {
        super(context, attrs);
        setLayoutResource(R.layout.radio_button_group_tabswitcher_preference);
    }

    public void setActivity(Activity activity) {
        mActivity = activity;
    }

    private static String option(int id) {
        if (id == R.id.radio_button_list) return "list";
        if (id == R.id.radio_button_original) return "original";
        if (id == R.id.radio_button_horizontal) return "horizontal";
        if (id == R.id.radio_button_grid) return "grid";
        if (id == R.id.radio_button_classic) return "classic";
        if (id == R.id.radio_button_desktop) return "desktop";
        return "default";
    }

    @Override
    public void onCheckedChanged(RadioGroup group, int checkedId) {
        if (checkedId == -1) return;
        SharedPreferences prefs = ContextUtils.getAppSharedPreferences();
        String selected = option(checkedId);
        if (selected.equals(prefs.getString("active_tabswitcher", "default"))) return;
        prefs.edit()
                .putString("active_tabswitcher", selected)
                .putBoolean("accessibility_tab_switcher", false)
                .apply();
        ToolbarSettings.AskForRelaunch(mActivity);
    }

    @Override
    public void onBindViewHolder(PreferenceViewHolder holder) {
        super.onBindViewHolder(holder);
        RadioButtonWithDescriptionLayout group =
                (RadioButtonWithDescriptionLayout) holder.findViewById(R.id.radio_button_group);
        group.setOnCheckedChangeListener(null);
        String selected = ContextUtils.getAppSharedPreferences().getString(
                "active_tabswitcher", "default");
        for (int i = 0; i < group.getChildCount(); ++i) {
            if (!(group.getChildAt(i) instanceof RadioButtonWithDescription)) continue;
            RadioButtonWithDescription button = (RadioButtonWithDescription) group.getChildAt(i);
            button.setChecked(option(button.getId()).equals(selected));
        }
        group.setOnCheckedChangeListener(this);
    }
}
