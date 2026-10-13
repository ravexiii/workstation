import Foundation
@testable import WorkStationKit

// Фиксированное время: со своим Date() у каждого вызова два «одинаковых» статуса не были бы равны
private let sampleNow = Date(timeIntervalSince1970: 1_800_000_000)

/** Карточка со всеми строками, как в разгар рабочего дня. */
func sampleClaudeStatus(context: Int = 18, state: SessionState = .working, incident: String? = nil) -> ClaudeStatus {
    ClaudeStatus(
        activity: ClaudeActivity(state: state, project: "my-app", otherSessions: 1),
        fiveHourLimit: UsageLimit(usedPercent: 23, resetsAt: sampleNow.addingTimeInterval(2 * 60 * 60)),
        weeklyLimit: UsageLimit(usedPercent: 74, resetsAt: sampleNow.addingTimeInterval(3 * 24 * 60 * 60)),
        context: ContextUsage(usedPercent: context, model: "Opus 5.5"),
        service: ServiceStatus(level: incident == nil ? .operational : .partialOutage, incident: incident)
    )
}
