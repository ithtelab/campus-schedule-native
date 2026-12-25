#!/usr/bin/env bash
set -euo pipefail
bundle_id="${1:?Expected app bundle identifier}"

if [[ "${CAMPUS_UI_FOCUS:-full}" == smart-agenda ]]; then
  tests=(-only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSmartAgendaTaskLinkOpensCorrectTerm)
elif [[ "${CAMPUS_UI_FOCUS:-full}" == exam-tasks ]]; then
  tests=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testExamReminderOptionsAndReadOnlyDetails
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAcademicReviewAndUndo
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAcademicConnectionCanBeClearedAfterStudentTermIsGone
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testCourseTaskAppearsInTodayAndCanBeCompleted
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSmartAgendaTaskLinkOpensCorrectTerm
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testNewTermSetupOpensEmptyTermWithImportActions
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunTeacherImportsCombinedClassTemplate
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTeacherImportExtendsCalendarWithoutLosingDraftOrDuplicatingCourse
  )
elif [[ "${CAMPUS_UI_FOCUS:-full}" == week-ink ]]; then
  xcrun simctl ui booted appearance light
  tests=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekConflictOpensBothCourses
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekSearchFindsCompactAndRescheduledRooms
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testReleaseStartsEmptyAndHasPrivacyPolicy
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAppearanceSwitchesAndDarkImport
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekNavigationReturnsToFocusAndExpandsWeekend
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekCurrentClassKeepsReadableDayAndDetailCards
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testInkTodayStripReturnsToTheActualDay
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekDayOpensCourseAndSupportsAddingAnotherCourse
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSettingsCategoriesAndWidgetGuide
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testCourseActionsCancelDeletionKeepsCourse
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testCourseTaskAppearsInTodayAndCanBeCompleted
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testNewTermSetupOpensEmptyTermWithImportActions
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSmartAgendaTaskLinkOpensCorrectTerm
  )
elif [[ "${CAMPUS_UI_FOCUS:-full}" == ink ]]; then
  # Run the entire suite, including widget destinations, ordinary course editing,
  # exam reminders, term creation, privacy and appearance regressions.
  xcrun simctl ui booted appearance light
  tests=(-only-testing:CampusCourseLinkUITests/CourseLinkUITests)
elif [[ "${CAMPUS_UI_FOCUS:-full}" == appearance-check ]]; then
  xcrun simctl ui booted appearance light
  tests=(-only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAppearanceSwitchesAndDarkImport)
elif [[ "${CAMPUS_UI_FOCUS:-full}" == release-check ]]; then
  tests=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testReleaseStartsEmptyAndHasPrivacyPolicy
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunStudentCanCalibrateAndAddCourse
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunDarkRestoreAndBackPreserveEmptyTerm
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunLargeTextAndReducedMotion
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunTeacherCanPrepareLesson
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFirstRunTeacherImportsCombinedClassTemplate
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTeachingAndStudyingKeepSameTimeCoursesSeparate
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testInkEmptyTodayOffersBothCourseActions
  )
elif [[ "${CAMPUS_UI_FOCUS:-full}" == campus-style ]]; then
  tests=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAppearanceRehearsalAndStaticMode
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testMilestonePreviewAndPin
  )
else
  tests=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSystemCourseLinksShowReadOnlySession
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testCourseLinkReturnsToTheLessonsSemester
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTodayCalibratesItsOwnSemesterWhenBrowsingTheNextOne
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testRolePrivacyAndLockScreenChoice
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testSmartAgendaTaskLinkOpensCorrectTerm
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testWeekConflictOpensBothCourses
  )
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" =~ ^(full|week-ink|course-links)$ ]]; then
  # The ink run already selects the entire test class.
  tests+=(
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testScheduleSharePreviewsOnlySelectedCourseAndKeepsLocalDetails
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testFreeTimePreviewIncludesOnlyChosenGap
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testPastedCSVMapsTitleAndEditsOneDraftWithoutSavingCourses
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testStudentTemplateSaveAndShareFollowSelectedFormat
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTeacherTemplateSaveAndSharePreserveImportDraft
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAssistantDefaultsToReadOnlyAndForgetsApproval
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testAssistantLoopbackListsToolsAndStopsInBackground
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testStudentAdjustmentDoesNotOfferTeachingSwap
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTeacherSwapPreviewsBothLessonsThenCancelsCommitsAndUndoes
    -only-testing:CampusCourseLinkUITests/CourseLinkUITests/testTeacherRescheduleRequiresConfirmationAndPreservesNextWeek
  )
fi

if [[ "${CAMPUS_UI_FOCUS:-full}" =~ ^(full|ink|week-ink|course-links|exam-tasks)$ ]]; then
  data_path=$(xcrun simctl get_app_container booted "$bundle_id" data)
  proof="$data_path/Documents/data-reliability-smoke.txt"
  if [[ -f "$proof" ]]; then printf WAIT > "$proof"; fi
  SIMCTL_CHILD_CAMPUS_SMOKE_TEST=data-reliability xcrun simctl launch --terminate-running-process booted "$bundle_id"
  for _ in {1..60}; do
    if [[ -f "$proof" ]] && grep -Eq '^(PASS|FAIL)' "$proof"; then break; fi
    sleep 1
  done
  cp "$proof" screenshots/data-reliability-smoke.txt
  cat screenshots/data-reliability-smoke.txt
  echo
  grep -q '^PASS' screenshots/data-reliability-smoke.txt
  xcrun simctl terminate booted "$bundle_id"
fi

# XCTest opens the actual URL, accepts the system confirmation, and asserts the visible UI.
simulator_id=$(node -p 'Object.values(JSON.parse(require("fs").readFileSync("screenshots/simulator.json","utf8")).devices).flat().find(d=>d.state==="Booted").udid')
export_results() {
  if [[ -d build/course-links.xcresult ]]; then
    xcrun xcresulttool export attachments --path build/course-links.xcresult --output-path screenshots/course-link-attachments || true
    xcrun xcresulttool get test-results summary --path build/course-links.xcresult > screenshots/course-links-test-summary.json || true
  fi
}
trap export_results EXIT
xcodebuild -project ios/CampusSchedule.xcodeproj -scheme CampusCourseLinks -configuration Release \
  -destination "platform=iOS Simulator,id=$simulator_id" -derivedDataPath ios/build \
  -resultBundlePath build/course-links.xcresult -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO "${tests[@]}" test

if [[ "${CAMPUS_UI_FOCUS:-full}" == smart-agenda ]]; then
  for appearance in light dark; do
    xcrun simctl ui "$simulator_id" appearance "$appearance"
    SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW=smart-agenda SIMCTL_CHILD_CAMPUS_PREVIEW_PERSONA=boy \
      xcrun simctl launch --terminate-running-process "$simulator_id" "$bundle_id"
    sleep 3
    xcrun simctl io "$simulator_id" screenshot "screenshots/smart-agenda-$appearance.png"
  done
elif [[ "${CAMPUS_UI_FOCUS:-full}" == exam-tasks ]]; then
  SIMCTL_CHILD_CAMPUS_WIDGET_PREVIEW=exam xcrun simctl launch --terminate-running-process "$simulator_id" "$bundle_id"
  sleep 3
  xcrun simctl io "$simulator_id" screenshot screenshots/exam-widget-layout.png
elif [[ "${CAMPUS_UI_FOCUS:-full}" == appearance-check ]]; then
  xcrun simctl launch --terminate-running-process "$simulator_id" "$bundle_id"
  for appearance in dark light; do
    xcrun simctl ui "$simulator_id" appearance "$appearance"
    sleep 3
    xcrun simctl io "$simulator_id" screenshot "screenshots/appearance-system-$appearance.png"
  done
fi
