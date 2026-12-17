import Foundation

public enum ReFocusAIPreferences {
    public static let defaultDocument = """
    # How I Work

    - Cycle-review reminders use three automatic reset blocks: Sol Block (06:00–12:00), Terra Block (12:00–18:00), and Luna Block (18:00–00:00). Unanswered cycle-review prompts reset when the block changes.
    - One cycle is 30 minutes. A task may use at most four cycles (two hours).
    - Start each day with no default tasks or reserved hours. Schedule Rest only if I ask for it. Preserve Rest tasks I have actually scheduled unless I explicitly ask to override them.
    - Exact times I give are authoritative. Put my requested task there, move any displaced non-routine work to Unscheduled, and report every moved task.
    - Untimed tasks belong in Unscheduled for their date. Keep that block hidden when empty and remind me to schedule its tasks when it is not empty.
    - When I insert a task or increase a task’s duration, push every later movable task forward by the same number of cycles while preserving order.
    - If pushed work reaches Rest, continue it after Rest. Never create an overlap and never silently cross midnight.
    - In a partial plan, keep explicitly timed tasks first and put untimed tasks after the last timed task, skipping occupied slots and Rest.
    - Match close task names to existing tasks before creating duplicates, and tell me when one name was interpreted as another.
    - New AI-created tasks use a concise custom MVP and exactly three concise custom subtasks.
    - Use the app’s live Asia/Dhaka date, time, and SQLite task state. Do not store mutable facts such as today’s tasks in this document.
    """

    public static let manualPlanningInstruction = "The planner has no automatic tasks or reserved hours. Never add or assume recurring Rest, university, routine, contest, or evening tasks. Respect only Rest actually scheduled on the date or explicitly requested in this conversation."
}

public struct AITokenUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var cachedInputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0, totalTokens: Int = 0, cachedInputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.cachedInputTokens = cachedInputTokens
    }

    public static let zero = AITokenUsage()

    public static func + (lhs: AITokenUsage, rhs: AITokenUsage) -> AITokenUsage {
        AITokenUsage(
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            totalTokens: lhs.totalTokens + rhs.totalTokens,
            cachedInputTokens: lhs.cachedInputTokens + rhs.cachedInputTokens
        )
    }
}
