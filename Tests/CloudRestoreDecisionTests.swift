import Foundation
import Testing
@testable import ScheduleCore

struct CloudRestoreDecisionTests {
    private let day = Date(timeIntervalSince1970: 1_797_984_000)

    private func time(_ hour: Int) -> Date {
        day.addingTimeInterval(TimeInterval(hour * 3600))
    }

    private func archive(_ room: String, exportedAt hour: Int) throws -> Data {
        let math = ArchivedCourse(id: "math", title: "高数", room: room, teacher: "陈老师", weekday: 2,
                                  startPeriod: 1, endPeriod: 1, color: "blue", weeks: [1, 2, 3, 4])
        let semester = ArchivedSemester(id: "fall", name: "秋季", startDate: day, totalWeeks: 4,
            periods: [ArchivedPeriod(index: 1, start: "08:00", end: "08:45")], courses: [math], exceptions: [])
        return try ScheduleArchive(exportedAt: time(hour), semesters: [semester]).validated().encoded()
    }

    @Test func olderExportCannotBecomeANewerWriteByRestampingIt() throws {
        let earlier = try archive("A101", exportedAt: 7)
        let cloud = StampedPayload(updatedAt: time(8), deviceID: "phone", payload: try archive("B202", exportedAt: 8))
        var local = StampedPayload(updatedAt: time(9), deviceID: "phone", payload: earlier)
        #expect(CloudSyncPlan.decide(local: local, remote: cloud, lastSyncedPayload: nil) == .conflict)
        #expect(CloudSyncPlan.decide(local: local, remote: cloud, lastSyncedPayload: cloud.payload) == .conflict)

        local.payload = try archive("C303", exportedAt: 9)
        #expect(CloudSyncPlan.decide(local: local, remote: cloud, lastSyncedPayload: nil) == .pushLocal)
        local.updatedAt = time(8)
        #expect(CloudSyncPlan.decide(local: local, remote: cloud, lastSyncedPayload: nil) == .conflict)
        local = StampedPayload(updatedAt: time(7), deviceID: "phone", payload: earlier)
        #expect(CloudSyncPlan.decide(local: local, remote: cloud, lastSyncedPayload: nil) == .applyRemote)
    }

    @Test func restoreSurvivesFreshExportAndOfflineEditsRegardlessOfBaseline() throws {
        // 实际恢复经 makeArchive() 重新导出，旧文件的 07:00 已不可见。云端时间在外层。
        let restored = try archive("A101", exportedAt: 9)
        let editedAfterRestore = try archive("C303", exportedAt: 10)
        let synced = CloudSyncPlan.canonicalPayload(try archive("B202", exportedAt: 8))
        let baselines: [Data?] = [nil, synced, restored, try archive("D404", exportedAt: 6)]
        for device in ["phone", "tablet"] {
            let cloud = StampedPayload(updatedAt: time(8), deviceID: device, payload: synced)
            for baseline in baselines {
                for local in [restored, editedAfterRestore] {
                    #expect(CloudSyncPlan.decide(snapshot: local, remote: cloud, lastSyncedPayload: baseline,
                                                 requiresRestoreComparison: true) == .conflict)
                }
            }
        }
    }

    @Test func identicalCopiesSyncButMissingCloudNeedsConsentOnlyAfterRestore() throws {
        let restored = try archive("A101", exportedAt: 9)
        var earlier = try ScheduleArchive.decoded(from: archive("A101", exportedAt: 7))
        earlier.appVersion = "1.0"
        earlier.semesters[0].courses[0].weeks.reverse()
        let cloud = StampedPayload(updatedAt: time(8), deviceID: "phone", payload: try earlier.encoded())
        #expect(CloudSyncPlan.decide(snapshot: restored, remote: cloud, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true) == .idle)
        #expect(CloudSyncPlan.decide(snapshot: restored, remote: nil, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true) == .confirmRestoreUpload)
        #expect(CloudSyncPlan.decide(snapshot: restored, remote: nil, lastSyncedPayload: nil,
                                     requiresRestoreComparison: false) == .pushLocal)
        #expect(CloudSyncPlan.decide(snapshot: nil, remote: cloud, lastSyncedPayload: nil,
                                     requiresRestoreComparison: false) == .applyRemote)
    }

    @Test func delayedInitialDownloadCannotReplaceRestoredOrSubsequentlyEditedContent() throws {
        let restored = try archive("A101", exportedAt: 9)
        let edited = try archive("C303", exportedAt: 10)
        let initial = try archive("B202", exportedAt: 8)
        let stamp = StampedPayload(updatedAt: time(9), deviceID: "phone",
                                   payload: CloudSyncPlan.canonicalPayload(restored))
        let echoed = try JSONDecoder().decode(StampedPayload.self, from: CloudSyncPlan.storageData(stamp))
        // 重新检查、确认后上传、重启后读到本机的回声，都不能授权采用稍后才收到的 B202。
        for baseline: Data? in [nil, restored, initial] {
            #expect(CloudSyncPlan.decide(snapshot: restored, remote: nil, lastSyncedPayload: baseline,
                                         requiresRestoreComparison: true) == .confirmRestoreUpload)
            #expect(CloudSyncPlan.decide(snapshot: restored, remote: echoed, lastSyncedPayload: baseline,
                                         requiresRestoreComparison: true, submittedRestore: stamp) == .restoreUploadPending)
            #expect(CloudSyncPlan.decide(snapshot: edited, remote: echoed, lastSyncedPayload: baseline,
                                         requiresRestoreComparison: true, submittedRestore: stamp) == .pushLocal)
            for device in ["phone", "tablet"] {
                let delayed = StampedPayload(updatedAt: time(8), deviceID: device, payload: initial)
                for current in [restored, edited] {
                    #expect(CloudSyncPlan.decide(snapshot: current, remote: delayed, lastSyncedPayload: baseline,
                                                 requiresRestoreComparison: true, submittedRestore: stamp) == .conflict)
                }
            }
        }
        var acknowledged = echoed
        acknowledged.deviceID = "tablet"
        #expect(CloudSyncPlan.decide(snapshot: restored, remote: acknowledged, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true, submittedRestore: stamp) == .idle)
        #expect(CloudSyncPlan.decide(snapshot: edited, remote: acknowledged, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true, submittedRestore: stamp) == .conflict)
    }

    @Test func canonicalizationKeepsTheLastOriginalLessonChangeBeforeSortingIDs() throws {
        var original = try ScheduleArchive.decoded(from: archive("A101", exportedAt: 7))
        let first = ArchivedException(id: "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF", courseID: "math",
                                      day: time(7), room: "B202")
        let last = ArchivedException(id: "00000000-0000-4000-8000-000000000000", courseID: "math",
                                     day: time(8), room: "C303")
        original.semesters[0].exceptions = [first, last]
        let ordered = try original.encoded()
        original.semesters[0].exceptions.reverse()
        let reversed = try original.encoded()
        let applied = try CloudSyncPlan.canonicalArchive(from: ordered)
        #expect(applied.semesters[0].exceptions == [last])
        let reverseApplied = try CloudSyncPlan.canonicalArchive(from: reversed)
        #expect(reverseApplied.semesters[0].exceptions == [first])
        #expect(CloudSyncPlan.canonicalPayload(ordered) != CloudSyncPlan.canonicalPayload(reversed))
        let cloud = StampedPayload(updatedAt: time(8), deviceID: "phone", payload: reversed)
        #expect(CloudSyncPlan.decide(snapshot: ordered, remote: cloud, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true) == .conflict)
        let normalized = try reverseApplied.encoded()
        #expect(CloudSyncPlan.decide(snapshot: normalized, remote: cloud, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true) == .idle)
    }

    @Test func unmodifiedSnapshotsAndOrdinaryOfflineWritesStillUseTheBaseline() throws {
        let local = try archive("A101", exportedAt: 9)
        let other = try archive("C303", exportedAt: 6)
        let cloud = StampedPayload(updatedAt: time(8), deviceID: "phone", payload: try archive("B202", exportedAt: 8))
        func decision(_ baseline: Data?) -> SyncDecision {
            CloudSyncPlan.decide(snapshot: local, remote: cloud, lastSyncedPayload: baseline,
                                 requiresRestoreComparison: false)
        }
        #expect(decision(nil) == .conflict)
        #expect(decision(other) == .conflict)
        #expect(decision(CloudSyncPlan.canonicalPayload(local)) == .applyRemote)
        #expect(decision(CloudSyncPlan.canonicalPayload(cloud.payload)) == .pushLocal)
    }

    @Test func explicitlyRestoredEmptySemesterIsStillCompared() throws {
        var empty = try ScheduleArchive.decoded(from: archive("A101", exportedAt: 7))
        empty.semesters[0].courses = []
        let data = try empty.validated().encoded()
        let cloud = StampedPayload(updatedAt: time(8), deviceID: "phone", payload: try archive("B202", exportedAt: 8))
        #expect(CloudSyncPlan.decide(snapshot: data, remote: cloud, lastSyncedPayload: nil,
                                     requiresRestoreComparison: true) == .conflict)
    }

    @Test func comparisonNamesBothRoomsEvenWhenCourseCountsMatch() throws {
        let local = try ScheduleArchive.decoded(from: archive("A101", exportedAt: 7))
        let cloud = try ScheduleArchive.decoded(from: archive("B202", exportedAt: 8))
        #expect(CloudArchiveComparison.summary(local) == CloudArchiveComparison.summary(cloud))
        let examples = CloudArchiveComparison.examples(local: local, remote: cloud)
        #expect(examples.contains { $0.contains("高数") && $0.contains("A101") && $0.contains("B202") })
        #expect(CloudArchiveComparison.examples(local: local, remote: local).isEmpty)
    }

    @Test func comparisonIncludesTasksAndIgnoresExportMetadataAndOrdering() throws {
        let data = try archive("A101", exportedAt: 7)
        var later = try ScheduleArchive.decoded(from: archive("A101", exportedAt: 9))
        later.semesters[0].courses[0].weeks.reverse()
        let here = try CloudSyncPlan.canonicalArchive(from: data)
        let same = try CloudSyncPlan.canonicalArchive(from: later.encoded())
        #expect(CloudArchiveComparison.examples(local: here, remote: same).isEmpty)
        later.semesters[0].courseTasks = [CourseTask(courseID: "math", title: "交作业")]
        let cloud = try CloudSyncPlan.canonicalArchive(from: later.encoded())
        #expect(CloudArchiveComparison.summary(cloud).contains("1 项待办"))
        #expect(CloudArchiveComparison.examples(local: here, remote: cloud).contains { $0.contains("待办") })
    }
}
