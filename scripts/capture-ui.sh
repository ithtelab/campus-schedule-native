#!/usr/bin/env bash
set -euo pipefail

mkdir -p screenshots
bundle_id=$(node -p "JSON.parse(require(\"fs\").readFileSync(\"app.json\",\"utf8\")).expo.ios.bundleIdentifier")
if [[ "${CAMPUS_SIMULATOR_READY:-}" != 1 ]]; then xcrun simctl bootstatus booted -b; fi
xcrun simctl list devices booted --json > screenshots/simulator.json
xcodebuild -version > screenshots/xcode.txt

app_path=$(find ios/build -type d -name 'CampusSchedule.app' -path '*iphonesimulator*' -print -quit)
if [[ -z "$app_path" ]]; then
  echo 'Simulator .app not found; screenshot capture cannot proceed.' >&2
  exit 1
fi

xcrun simctl install booted "$app_path"
xcrun simctl status_bar booted override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100

# Render actual SwiftUI views before XCTest. Even a test crash leaves the preview set
# available for inspection. The app's simulator fixtures never load personal data.
ink_clock='9:41'
capture_ink() {
  local name="$1" persona="$2" density="$3" clock="$4"
  local tab=today
  if [[ "${CAMPUS_UI_FOCUS:-full}" == week-ink ]]; then tab=week; fi
  shift 4
  if [[ "$clock" != "$ink_clock" ]]; then
    xcrun simctl status_bar booted override --time "$clock"
    ink_clock="$clock"
  fi
  env SIMCTL_CHILD_CAMPUS_PREVIEW_TAB="$tab" SIMCTL_CHILD_CAMPUS_PREVIEW_PERSONA="$persona" \
    SIMCTL_CHILD_CAMPUS_PREVIEW_DENSITY="$density" "$@" \
    xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 2
  local image="screenshots/ink-$name.png"
  for attempt in 1 2 3 4; do
    xcrun simctl io booted screenshot "$image"
    if build/check-ink-frame "$image"; then break; fi
    if [[ $attempt -eq 4 ]]; then
      echo "FAIL: no app content was visible in $image" >&2
      return 1
    fi
    sleep 1
  done
  # The gallery writes a new layout report for each persona. Keep all three.
  if [[ "$name" == live-1-* || "$name" == live-cat ]]; then
    local report="screenshots/ink-$name-layout.txt"
    if [[ "$name" == live-cat ]]; then report=screenshots/live-layout-test.txt; fi
    cp "$ink_data_path/Documents/live-layout-smoke.txt" "$report" || echo 'FAIL: missing layout report' > "$report"
  fi
}

if [[ "${CAMPUS_UI_FOCUS:-full}" =~ ^(ink|week-ink|release-check)$ && "${CAMPUS_INK_PHASE:-all}" != interactions ]]; then
  if [[ ! -x build/check-ink-frame || scripts/check-ink-frame.swift -nt build/check-ink-frame ]]; then
    mkdir -p build
    xcrun --sdk macosx swiftc scripts/check-ink-frame.swift -o build/check-ink-frame
  fi
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" == release-check ]]; then
  xcrun simctl ui booted appearance light
  capture_ink 06-empty-light girl light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=empty
  # Restore the ordinary cold launch used by the first-install test.
  xcrun simctl terminate booted "$bundle_id"
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" == week-ink && "${CAMPUS_INK_PHASE:-all}" != interactions ]]; then
  xcrun simctl ui booted appearance light
  capture_ink week-01-five-light girl rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense
  capture_ink week-02-seven-light cat rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=long SIMCTL_CHILD_CAMPUS_PREVIEW_WEEKEND=1
  capture_ink week-03-list-light boy rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense SIMCTL_CHILD_CAMPUS_PREVIEW_LIST=1
  capture_ink week-04-ongoing-light girl rich 10:42 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=active
  capture_ink week-05-moved-light cat rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=moved
  capture_ink week-06-conflict-light boy light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=conflict
  capture_ink week-07-empty-light girl light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=empty
  capture_ink week-08-off-light girl off 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense
  capture_ink week-09-long-light boy rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=focus-long
  capture_ink week-10-sparse-light cat light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=sparse
  capture_ink week-11-colors-light girl rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense SIMCTL_CHILD_CAMPUS_PREVIEW_WEEK_COLORS=1
  xcrun simctl ui booted appearance dark
  capture_ink week-12-five-dark boy rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense
  capture_ink week-13-changes-dark girl rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=changes
  capture_ink week-14-large-type-dark cat light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=focus-long SIMCTL_CHILD_CAMPUS_PREVIEW_ACCESSIBILITY=1
  capture_ink week-15-free-dark boy rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=free-week
  if [[ "${CAMPUS_INK_PHASE:-all}" == gallery ]]; then exit 0; fi
  xcrun simctl terminate booted "$bundle_id"
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" == ink && "${CAMPUS_INK_PHASE:-all}" != interactions ]]; then
  ink_data_path=$(xcrun simctl get_app_container booted "$bundle_id" data)
  for appearance in light dark; do
    xcrun simctl ui booted appearance "$appearance"
    if [[ "$appearance" == light ]]; then
      hero=girl
      alternate=boy
    else
      hero=boy
      alternate=girl
    fi
    capture_ink "01-next-$appearance-$hero" "$hero" rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=regular
    capture_ink "02-moved-$appearance-$alternate" "$alternate" rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=moved
    capture_ink "03-class-$appearance-$hero" "$hero" rich 10:42 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=active
    capture_ink "04-task-$appearance-cat" cat rich 14:36 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=tasks
    capture_ink "05-done-$appearance-$alternate" "$alternate" rich 19:46 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=done
    capture_ink "06-empty-$appearance" "$hero" light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=empty
    capture_ink "07-settings-$appearance-$alternate" "$alternate" rich 9:41 \
      SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=appearance
    capture_ink "08-icons-$appearance" "$hero" rich 9:41 SIMCTL_CHILD_CAMPUS_INK_GALLERY=1
    capture_ink "09-detail-$appearance" "$hero" rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=moved SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=detail
    capture_ink "detail-regular-$appearance" "$alternate" light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=regular SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=detail
    capture_ink "detail-active-$appearance" cat rich 10:42 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=active SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=detail
    capture_ink "10-week-$appearance" "$hero" rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense
    capture_ink "11-exams-$appearance" "$alternate" light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=exams
    capture_ink "12-milestones-$appearance" cat rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=milestones
    capture_ink "13-import-$appearance" "$alternate" light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=import
    capture_ink "14-preferences-$appearance" cat rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings
    for section in schedule reminders data widgets; do
      capture_ink "settings-$section-$appearance" "$hero" rich 9:41 \
        SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET="$section"
    done
    for gallery in home lock large smart-agenda exam milestone accented; do
      capture_ink "widget-$gallery-$appearance-$hero" "$hero" rich 9:41 SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW="$gallery"
    done
    # Live and accessory screenshots are layout previews, not system-hosted activities.
    for mode in 1 change ended teaching; do
      capture_ink "live-$mode-$appearance-$alternate" "$alternate" rich 9:41 SIMCTL_CHILD_CAMPUS_LIVE_PREVIEW="$mode"
    done
  done
  xcrun simctl ui booted appearance light
  for persona in girl boy cat; do
    capture_ink "poses-$persona" "$persona" rich 9:41 SIMCTL_CHILD_CAMPUS_INK_GALLERY=poses
  done
  capture_ink today-off boy off 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=regular
  capture_ink today-static girl light 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_SCENE=regular SIMCTL_CHILD_CAMPUS_PREVIEW_EFFECTS=staticOnly
  capture_ink today-large-type boy rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=focus-long SIMCTL_CHILD_CAMPUS_PREVIEW_ACCESSIBILITY=1
  capture_ink today-long cat rich 9:41 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=focus-long
  capture_ink widget-long cat rich 9:41 SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW=long
  capture_ink widget-empty cat light 9:41 SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW=empty
  capture_ink widget-off boy off 9:41 SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW=home
  capture_ink live-cat cat light 9:41 SIMCTL_CHILD_CAMPUS_LIVE_PREVIEW=1
  for report in screenshots/ink-live-1-*-layout.txt screenshots/live-layout-test.txt; do
    cat "$report"
    echo
    if ! grep -q '^PASS' "$report" || grep -q '^FAIL' "$report"; then
      echo "Live Activity layout verification failed in $report" >&2
      exit 1
    fi
  done
  if [[ "${CAMPUS_INK_PHASE:-all}" == gallery ]]; then exit 0; fi
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" != full ]]; then
  bash scripts/capture-course-links.sh "$bundle_id"
  exit
fi

for appearance in light dark; do
  xcrun simctl ui booted appearance "$appearance"
  for gallery in desktop lock; do
    SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW="$gallery" xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot "screenshots/widget-${gallery}-${appearance}-preview.png"
  done
done

for appearance in light dark; do
  xcrun simctl ui booted appearance "$appearance"
  for tab in today week settings; do
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB="$tab" xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot "screenshots/${tab}-${appearance}.png"
  done
  for screen in course academic; do
    tab=today
    if [[ "$screen" == academic ]]; then tab=settings; fi
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB="$tab" SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET="$screen" xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot "screenshots/${screen}-${appearance}.png"
  done
  # 新增功能页面：学期列表、导入、考试安排。
  for screen in terms import exams exam-editor milestones milestone-editor appearance; do
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=settings SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET="$screen" xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot "screenshots/${screen}-${appearance}.png"
  done
  # 单双周角标与调课提示。
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=changes xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/week-changes-${appearance}.png"
  # 课表顶部状态条：正在上课 / 下一节。
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=10:30 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/week-now-class-${appearance}.png"
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=12:00 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/week-now-upcoming-${appearance}.png"
  # 今日页顶部的考试倒计时条。
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=10:30 SIMCTL_CHILD_CAMPUS_PREVIEW_EXAMS=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/today-exam-banner-${appearance}.png"
  # 今日页收尾的三种状态：有课未上完、全部上完、当天无课。
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=10:30 SIMCTL_CHILD_CAMPUS_PREVIEW_SCROLL=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/today-ending-pending-${appearance}.png"
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=21:00 SIMCTL_CHILD_CAMPUS_PREVIEW_SCROLL=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/today-ending-done-${appearance}.png"
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=empty SIMCTL_CHILD_CAMPUS_PREVIEW_SCROLL=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/today-ending-empty-${appearance}.png"
  if [[ "$appearance" == dark ]]; then
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=10:30 xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot screenshots/today-ongoing-dark.png
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=21:00 xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot screenshots/today-finished-dark.png
    SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_SHEET=detail xcrun simctl launch --terminate-running-process booted "$bundle_id"
    sleep 3
    xcrun simctl io booted screenshot screenshots/course-detail-dark.png
  fi
done

xcrun simctl ui booted appearance light
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_WEEKEND=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/week-seven-days.png
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_ACCESSIBILITY=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/week-accessibility.png
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_ACCESSIBILITY=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/today-accessibility.png
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=10:30 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/today-ongoing.png
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=legacy-art SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=week SIMCTL_CHILD_CAMPUS_PREVIEW_WEEKEND=1 SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=long xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/week-long-text.png

# 读取原生打包资源，并通过实际滚动验证 Section 吸顶，而非只截一张静态卡片。
data_path=$(xcrun simctl get_app_container booted "$bundle_id" data)
cp "$data_path/Documents/campus-assets-smoke.txt" screenshots/campus-assets-test.txt
grep -q '^PASS' screenshots/campus-assets-test.txt
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=data-reliability xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
cp "$data_path/Documents/data-reliability-smoke.txt" screenshots/data-reliability-smoke.txt
grep -q '^PASS' screenshots/data-reliability-smoke.txt
# 课程卡片不再吸顶，改为验证长列表滚动到底部的排版。
for appearance in light dark; do
  xcrun simctl ui booted appearance "$appearance"
  SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=dense SIMCTL_CHILD_CAMPUS_PREVIEW_SCROLL=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/today-scrolled-${appearance}.png"
done
xcrun simctl ui booted appearance light
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=focus-long xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/today-long-text.png
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_TIME=21:00 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/today-finished.png
SIMCTL_CHILD_CAMPUS_PREVIEW_TAB=today SIMCTL_CHILD_CAMPUS_PREVIEW_LAYOUT=empty SIMCTL_CHILD_CAMPUS_PREVIEW_REDUCE_MOTION=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/today-empty.png

# Record the real native frame player. It uses the same action entry points as avatar/course buttons.
xcrun simctl ui booted appearance dark
SIMCTL_CHILD_CAMPUS_CHARACTER_PREVIEW=smoke xcrun simctl launch --terminate-running-process booted "$bundle_id"
xcrun simctl io booted recordVideo --codec=h264 screenshots/campus-interactions.mp4 &
record_pid=$!
sleep 48
kill -INT "$record_pid"
wait "$record_pid" || true
cp "$data_path/Documents/campus-interaction-smoke.txt" screenshots/campus-interaction-test.txt
grep -q '^PASS' screenshots/campus-interaction-test.txt
if grep -q '^FAIL' screenshots/campus-interaction-test.txt; then exit 1; fi
xcrun simctl io booted screenshot screenshots/campus-interaction-finished.png
xcrun simctl ui booted appearance light

# Regression proofs for real decoded frames, constrained activity content and non-destructive toss.
for style in boy girl; do
  SIMCTL_CHILD_CAMPUS_CHARACTER_PREVIEW=frames SIMCTL_CHILD_CAMPUS_FRAME_STYLE="$style" xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  xcrun simctl io booted screenshot "screenshots/frames-${style}.png"
done
SIMCTL_CHILD_CAMPUS_LIVE_PREVIEW=1 xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
xcrun simctl io booted screenshot screenshots/live-layout-preview.png
cp "$data_path/Documents/live-layout-smoke.txt" screenshots/live-layout-test.txt
if grep -q '^FAIL' screenshots/live-layout-test.txt; then exit 1; fi

# Verify the empty personal store before seeding the simulator-only persistence fixture.
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=clean xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
data_path=$(xcrun simctl get_app_container booted "$bundle_id" data)
cp "$data_path/Documents/clean-launch-smoke.txt" screenshots/clean-launch-test.txt
grep -q '^PASS' screenshots/clean-launch-test.txt
xcrun simctl io booted screenshot screenshots/clean-launch-week.png

# 使用独立的个人数据模式检查 SwiftData 写入及进程重启后读回。
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=seed xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
data_path=$(xcrun simctl get_app_container booted "$bundle_id" data)
grep -q PASS "$data_path/Documents/persistence-smoke.txt"
xcrun simctl terminate booted "$bundle_id"
printf WAIT > "$data_path/Documents/persistence-smoke.txt"
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=reload xcrun simctl launch booted "$bundle_id"
sleep 3
grep -q PASS "$data_path/Documents/persistence-smoke.txt"
cp "$data_path/Documents/persistence-smoke.txt" screenshots/persistence-test.txt
cp "$data_path/Documents/snapshot-smoke.txt" screenshots/shared-snapshot-test.txt
if grep -q '^FAIL' screenshots/shared-snapshot-test.txt; then
  echo 'Shared snapshot round trip failed.' >&2
  exit 1
fi

# 实际向模拟器系统请求 Live Activity，而不是把普通卡片当成灵动岛截图。
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=live xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
cp "$data_path/Documents/activity-smoke.txt" screenshots/activity-start-test.txt
if grep -q '^PASS' screenshots/activity-start-test.txt; then
  xcrun simctl launch booted com.apple.Preferences
  sleep 3
  xcrun simctl io booted screenshot screenshots/activity-in-background.png
  sleep 22
  xcrun simctl io booted screenshot screenshots/activity-after-end-time.png
  SIMCTL_CHILD_CAMPUS_SMOKE_TEST=live-audit xcrun simctl launch --terminate-running-process booted "$bundle_id"
  sleep 3
  cp "$data_path/Documents/activity-smoke.txt" screenshots/activity-end-audit.txt
fi
SIMCTL_CHILD_CAMPUS_SMOKE_TEST=live-intent xcrun simctl launch --terminate-running-process booted "$bundle_id"
sleep 3
cp "$data_path/Documents/activity-smoke.txt" screenshots/activity-end-intent-test.txt
if grep -q '^FAIL' screenshots/activity-end-intent-test.txt; then exit 1; fi
