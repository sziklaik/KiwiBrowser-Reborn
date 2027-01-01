package org.chromium.chrome.browser.ntp;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.text.InputFilter;
import android.text.InputType;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.DragEvent;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.chromium.base.Callback;
import org.chromium.base.ContextUtils;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.profiles.Profile;
import org.chromium.components.favicon.LargeIconBridge;
import org.chromium.url.GURL;
import org.json.JSONException;
import org.json.JSONObject;

/** User-pinned websites on regular new tabs. No remote tile or logo service. */
final class KiwiSiteTiles extends GridLayout
    implements SharedPreferences.OnSharedPreferenceChangeListener {
  private static final String KEY = "new_tab_page_tiles";
  private final SharedPreferences prefs = ContextUtils.getAppSharedPreferences();
  private final List<Site> sites = new ArrayList<>();
  private final Callback<String> navigate;
  private final LargeIconBridge icons;
  private final Runnable changed;
  private AlertDialog editor;
  private boolean destroyed;

  private static final class Site {
    final String name;
    final GURL url;
    final int position;

    Site(String name, GURL url, int position) {
      this.name = name;
      this.url = url;
      this.position = position;
    }
  }

  KiwiSiteTiles(Activity activity, Profile profile, Callback<String> navigate, Runnable changed) {
    super(activity);
    this.navigate = navigate;
    this.changed = changed;
    icons = new LargeIconBridge(profile);
    setPadding(dp(12), dp(4), dp(12), dp(8));
  }

  @Override
  protected void onAttachedToWindow() {
    super.onAttachedToWindow();
    if (destroyed) return;
    prefs.registerOnSharedPreferenceChangeListener(this);
    load();
  }

  @Override
  protected void onDetachedFromWindow() {
    prefs.unregisterOnSharedPreferenceChangeListener(this);
    closeEditor();
    super.onDetachedFromWindow();
  }

  private void closeEditor() {
    if (editor != null) editor.dismiss();
    editor = null;
  }

  void destroy() {
    if (destroyed) return;
    destroyed = true;
    prefs.unregisterOnSharedPreferenceChangeListener(this);
    closeEditor();
    icons.destroy();
  }

  @Override
  public void onSharedPreferenceChanged(SharedPreferences preferences, String key) {
    if (!KEY.equals(key) || destroyed) return;
    load();
    changed.run();
  }

  private static boolean website(GURL url) {
    return url.isValid() && ("http".equals(url.getScheme()) || "https".equals(url.getScheme()))
        && !url.getHost().isEmpty() && url.getUsername().isEmpty() && url.getPassword().isEmpty();
  }

  private void load() {
    sites.clear();
    Set<String> entries = prefs.getStringSet(KEY, null);
    if (entries != null) {
      for (String entry : entries) {
        try {
          JSONObject data = new JSONObject(entry);
          GURL url = new GURL(data.getString("url"));
          String title = data.getString("title").trim();
          if (!title.isEmpty() && website(url)) {
            sites.add(new Site(title, url, data.getInt("position")));
          }
        } catch (JSONException ignored) {
          // A single malformed saved entry must not prevent opening a new tab.
        }
      }
      Collections.sort(sites, (a, b) -> Integer.compare(a.position, b.position));
    }
    render();
  }

  private void save() {
    Set<String> entries = new HashSet<>();
    for (int i = 0; i < sites.size(); i++) {
      Site site = sites.get(i);
      try {
        entries.add(new JSONObject().put("position", i).put("title", site.name)
            .put("url", site.url.getSpec()).toString());
      } catch (JSONException invalid) {
        load();
        return;
      }
    }
    prefs.edit().putStringSet(KEY, entries).apply();
  }

  private int dp(int value) {
    return Math.round(value * getResources().getDisplayMetrics().density);
  }

  @Override
  protected void onConfigurationChanged(Configuration config) {
    super.onConfigurationChanged(config);
    if (!destroyed && isAttachedToWindow()) render();
  }

  private void render() {
    removeAllViews();
    int width = getResources().getConfiguration().screenWidthDp;
    int count = sites.isEmpty() ? 1 : Math.max(3, Math.min(7, width / 88));
    setColumnCount(count);
    for (int i = 0; i <= sites.size(); i++) {
      Site site = i == sites.size() ? null : sites.get(i);
      GridLayout.LayoutParams params = new GridLayout.LayoutParams(
          GridLayout.spec(i / count), GridLayout.spec(i % count, 1, GridLayout.FILL, 1f));
      params.width = 0;
      params.height = LayoutParams.WRAP_CONTENT;
      addView(makeButton(site), params);
    }
  }

  private View makeButton(Site site) {
    LinearLayout cell = new LinearLayout(getContext());
    cell.setOrientation(LinearLayout.VERTICAL);
    cell.setGravity(Gravity.CENTER);
    cell.setPadding(dp(3), dp(8), dp(3), dp(8));
    cell.setMinimumHeight(dp(48));
    cell.setFocusable(true);
    TypedValue background = new TypedValue();
    if (getContext().getTheme().resolveAttribute(
            android.R.attr.selectableItemBackground, background, true)) {
      cell.setBackgroundResource(background.resourceId);
    }
    String add = getResources().getString(R.string.kiwi_add_website);
    TextView title = new TextView(getContext());
    title.setGravity(Gravity.CENTER);
    title.setTextSize(13);
    title.setMaxLines(2);
    title.setEllipsize(TextUtils.TruncateAt.END);
    if (sites.isEmpty()) {
      title.setText("+  " + add);
      cell.addView(title);
    } else {
      FrameLayout icon = new FrameLayout(getContext());
      TextView letter = new TextView(getContext());
      letter.setTextSize(21);
      letter.setTextColor(Color.WHITE);
      letter.setGravity(Gravity.CENTER);
      letter.setText(site == null ? "+" : site.name.substring(0, site.name.offsetByCodePoints(0, 1)));
      GradientDrawable disc = new GradientDrawable();
      disc.setShape(GradientDrawable.OVAL);
      disc.setColor(site == null ? 0xff386a50 : 0xff465d73);
      letter.setBackground(disc);
      icon.addView(letter, dp(40), dp(40));
      cell.addView(icon, dp(40), dp(40));
      if (site != null) {
        icons.getLargeIconForUrl(site.url, dp(32), (image, color, fallback, type) -> {
          if (destroyed || image == null || cell.getParent() != this) return;
          ImageView bitmap = new ImageView(getContext());
          bitmap.setImageBitmap(image);
          letter.setVisibility(GONE);
          icon.addView(bitmap, new FrameLayout.LayoutParams(dp(32), dp(32), Gravity.CENTER));
        });
      }
      title.setPadding(0, dp(4), 0, 0);
      title.setText(site == null ? add : site.name);
      cell.addView(title, LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
    }
    cell.setContentDescription(site == null ? add : site.name + ", " + site.url.getHost());
    cell.setOnClickListener(v -> {
      if (site == null) edit(null);
      else navigate.onResult(site.url.getSpec());
    });
    if (site != null) {
      cell.setOnLongClickListener(v -> {
        if (!v.isInTouchMode() || sites.size() < 2 || !startMove(v, site)) edit(site);
        return true;
      });
      cell.setOnDragListener((v, event) -> {
        Object source = event.getLocalState();
        if (!(source instanceof Site) || !sites.contains(source)) return false;
        switch (event.getAction()) {
          case DragEvent.ACTION_DRAG_ENTERED:
            v.setPressed(true);
            break;
          case DragEvent.ACTION_DRAG_EXITED:
          case DragEvent.ACTION_DRAG_ENDED:
            v.setPressed(false);
            break;
          case DragEvent.ACTION_DROP:
            v.setPressed(false);
            post(() -> drop((Site) source, site));
            break;
          default:
            break;
        }
        return true;
      });
    }
    return cell;
  }

  @SuppressWarnings("deprecation")
  private boolean startMove(View view, Site site) {
    ClipData data = ClipData.newPlainText("", "");
    View.DragShadowBuilder shadow = new View.DragShadowBuilder(view);
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
      return view.startDragAndDrop(data, shadow, site, 0);
    }
    return view.startDrag(data, shadow, site, 0);
  }

  private void drop(Site source, Site target) {
    if (destroyed || !isAttachedToWindow()) return;
    int destination = sites.indexOf(target);
    if (destination < 0 || !sites.contains(source)) return;
    if (source == target) {
      edit(source);
    } else {
      sites.remove(source);
      sites.add(destination, source);
      save();
    }
  }

  private void edit(Site original) {
    LinearLayout fields = new LinearLayout(getContext());
    fields.setOrientation(LinearLayout.VERTICAL);
    fields.setPadding(dp(22), dp(10), dp(22), 0);
    EditText name = new EditText(getContext());
    name.setSingleLine(true);
    name.setHint(R.string.kiwi_website_name);
    name.setFilters(new InputFilter[] {new InputFilter.LengthFilter(80)});
    fields.addView(name);
    EditText address = new EditText(getContext());
    address.setSingleLine(true);
    address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
    address.setHint("https://");
    fields.addView(address);
    AlertDialog.Builder builder = new AlertDialog.Builder(getContext())
        .setTitle(original == null ? R.string.kiwi_add_website : R.string.kiwi_edit_website)
        .setView(fields)
        .setNegativeButton(android.R.string.cancel, null)
        .setPositiveButton(R.string.save, null);
    if (original != null) {
      name.setText(original.name);
      address.setText(original.url.getSpec());
      builder.setNeutralButton(R.string.delete, (dialog, which) -> {
        if (sites.remove(original)) save();
      });
    }
    AlertDialog dialog = editor = builder.show();
    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
      String raw = address.getText().toString().trim();
      if (!raw.contains("://")) raw = "https://" + raw;
      GURL url = new GURL(raw);
      if (!website(url)) {
        address.setError(getResources().getString(R.string.kiwi_invalid_website));
        return;
      }
      String label = name.getText().toString().trim();
      if (label.isEmpty()) label = url.getHost();
      int position = original == null ? sites.size() : sites.indexOf(original);
      if (position >= 0) {
        Site site = new Site(label, url, position);
        if (original == null) sites.add(site);
        else sites.set(position, site);
        save();
      }
      dialog.dismiss();
    });
  }
}
