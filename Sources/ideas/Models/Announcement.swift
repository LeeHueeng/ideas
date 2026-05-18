import Foundation

struct Announcement: Codable, Hashable {
    var title: String
    var host: String
    var topic: String
    var participantTarget: String
    var deliverables: String
    var criteria: String
    var schedule: String
    var restrictions: String
    var rawText: String
    var sourceFilename: String?

    static func empty() -> Announcement {
        Announcement(
            title: "",
            host: "",
            topic: "",
            participantTarget: "",
            deliverables: "",
            criteria: "",
            schedule: "",
            restrictions: "",
            rawText: "",
            sourceFilename: nil
        )
    }

    var summaryBlock: String {
        """
        - 대회명: \(title)
        - 주최/주관: \(host)
        - 주제: \(topic)
        - 참가 대상: \(participantTarget)
        - 제출물: \(deliverables)
        - 심사 기준: \(criteria)
        - 일정: \(schedule)
        - 제한 조건: \(restrictions)
        """
    }
}
