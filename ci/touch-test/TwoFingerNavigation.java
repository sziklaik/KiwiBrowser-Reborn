// Test-only instrumentation for a disposable Pixel 5 AVD. Runs in its own
// package so it cannot load code or read data from the installed browser.
package test.kiwi.touch;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.MotionEvent.PointerCoords;
import android.view.MotionEvent.PointerProperties;

public final class TwoFingerNavigation extends Instrumentation {
  private long downTime;
  private boolean stack;
  private int span = 540;

  @Override
  public void onCreate(Bundle args) {
    super.onCreate(args);
    stack = args != null && "stack".equals(args.getString("gesture"));
    start();
  }

  private void send(UiAutomation ui, int action, int count) {
    PointerProperties[] props = new PointerProperties[count];
    PointerCoords[] coords = new PointerCoords[count];
    for (int i = 0; i < count; ++i) {
      props[i] = new PointerProperties();
      props[i].id = i;
      props[i].toolType = MotionEvent.TOOL_TYPE_FINGER;
      coords[i] = new PointerCoords();
      coords[i].x = stack ? 540 : 380 + 310 * i;
      coords[i].y = stack ? 620 + span * i : 930;
      coords[i].pressure = 1;
      coords[i].size = 1;
    }
    MotionEvent event =
        MotionEvent.obtain(
            downTime,
            SystemClock.uptimeMillis(),
            action,
            count,
            props,
            coords,
            0,
            0,
            1,
            1,
            0,
            0,
            InputDevice.SOURCE_TOUCHSCREEN,
            0);
    try {
      if (!ui.injectInputEvent(event, true)) {
        throw new AssertionError("Touch injection failed for action " + action);
      }
    } finally {
      event.recycle();
    }
  }

  @Override
  public void onStart() {
    UiAutomation ui = getUiAutomation();
    downTime = SystemClock.uptimeMillis();
    send(ui, MotionEvent.ACTION_DOWN, 1);
    SystemClock.sleep(65);
    int secondFinger = 1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT;
    send(ui, MotionEvent.ACTION_POINTER_DOWN | secondFinger, 2);
    if (stack) {
      // Pinch across two visible previews on the Pixel 5 virtual display.
      for (int i = 0; i < 16; ++i) {
        span -= 22;
        send(ui, MotionEvent.ACTION_MOVE, 2);
        SystemClock.sleep(32);
      }
    } else {
      // Keep both touches active while the local test document navigates.
      SystemClock.sleep(4000);
    }
    send(ui, MotionEvent.ACTION_POINTER_UP | secondFinger, 2);
    send(ui, MotionEvent.ACTION_UP, 1);
    finish(Activity.RESULT_OK, new Bundle());
  }
}
