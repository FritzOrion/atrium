import DesignSystem
import ModuleKit

/// The modules still to come, with the phase each arrives in (PLAN.md §11).
/// As each one is built, its real module replaces its entry here. Glyphs come from each accent role.
public enum PlaceholderCatalog {
    @MainActor
    public static var all: [ComingSoonModule] {
        [
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .assistant,
                    title: "Assistant",
                    accent: .assistant,
                    group: .main,
                    order: 1,
                    phonePlacement: .assistant,
                    summary: "Your ChatGPT and Claude accounts, plus an assistant that knows your HQ."
                ),
                arrives: "Phase 2 (the ChatGPT and Claude tabs in Phase 1)",
                highlights: [
                    "Claude and ChatGPT side by side, signed in with your own accounts",
                    "An HQ assistant that can see your tasks, calendar and notes",
                    "Every change it suggests waits for your OK",
                ]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .planner,
                    title: "Planner & Habits",
                    shortTitle: "Planner",
                    accent: .planner,
                    group: .plan,
                    order: 0,
                    phonePlacement: .tab,
                    summary: "Your day plan, time blocks, habits and focus sessions."
                ),
                arrives: "Phase 1",
                highlights: ["Time blocks for the day", "Habits with streaks", "Focus sessions with a timer"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .tasks,
                    title: "Tasks & Notes",
                    shortTitle: "Tasks",
                    accent: .tasks,
                    group: .plan,
                    order: 1,
                    phonePlacement: .library,
                    summary: "Your to-do list and notes, linked to everything else."
                ),
                arrives: "Phase 1",
                highlights: ["Tasks with a daily Top 3", "Notes that link to anything", "Capture from anywhere"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .calendar,
                    title: "Calendar",
                    accent: .calendar,
                    group: .plan,
                    order: 2,
                    phonePlacement: .library,
                    summary: "All your calendars in one place."
                ),
                arrives: "Phase 1",
                highlights: ["Day and week views", "Every calendar together", "Join links one tap away"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .booking,
                    title: "Booking",
                    accent: .booking,
                    group: .plan,
                    order: 3,
                    phonePlacement: .library,
                    summary: "Booking pages so people can book time with you."
                ),
                arrives: "Phase 5",
                highlights: [
                    "Your own booking pages", "Rules for when people can book", "Bookings land on the right calendar",
                ]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .important,
                    title: "Important",
                    accent: .important,
                    group: .inbox,
                    order: 0,
                    phonePlacement: .inbox,
                    summary: "Only what needs you, from every module."
                ),
                arrives: "Phase 1",
                highlights: ["One place for every alert", "Quiet hours", "Nothing that can wait"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .email,
                    title: "Email",
                    accent: .email,
                    group: .inbox,
                    order: 1,
                    phonePlacement: .inbox,
                    summary: "Important mail first; the rest sorted out of the way."
                ),
                arrives: "Phase 3",
                highlights: [
                    "Important mail first", "Everything else sorted into Other and Feed",
                    "Alerts only for what matters",
                ]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .news,
                    title: "News",
                    accent: .news,
                    group: .inbox,
                    order: 2,
                    phonePlacement: .inbox,
                    summary: "A short morning edition, ranked by your interests."
                ),
                arrives: "Phase 5",
                highlights: ["About five minutes a day", "Ranked by your interests", "Finite: it ends"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .workouts,
                    title: "Workouts",
                    accent: .workouts,
                    group: .bodyAndMind,
                    order: 0,
                    phonePlacement: .library,
                    summary: "Your training program, fast set logging and readiness."
                ),
                arrives: "Phase 4",
                highlights: [
                    "Your program, imported from a spreadsheet", "Fast set logging", "Readiness from Apple Health",
                ]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .brain,
                    title: "Brain Training",
                    shortTitle: "Brain",
                    accent: .brain,
                    group: .bodyAndMind,
                    order: 1,
                    phonePlacement: .library,
                    summary: "Track your training and measure what you're working on."
                ),
                arrives: "Phase 4",
                highlights: ["A training log", "Short attention and memory checks", "Progress over time"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .journal,
                    title: "Journal",
                    accent: .journal,
                    group: .reflect,
                    order: 0,
                    phonePlacement: .library,
                    summary: "Check-ins and entries, encrypted on your devices."
                ),
                arrives: "Phase 1",
                highlights: ["Daily check-ins", "Entries encrypted on your devices", "Morning and evening prompts"]
            ),
            ComingSoonModule(
                descriptor: ModuleDescriptor(
                    id: .insights,
                    title: "Insights & Reviews",
                    shortTitle: "Insights",
                    accent: .insights,
                    group: .reflect,
                    order: 1,
                    phonePlacement: .library,
                    summary: "Your weekly review and the trends across HQ."
                ),
                arrives: "Phase 1 (weekly review) and Phase 6 (insights)",
                highlights: [
                    "A guided weekly review", "Trends across modules", "Numbers computed in code, explained in words",
                ]
            ),
        ]
    }
}
