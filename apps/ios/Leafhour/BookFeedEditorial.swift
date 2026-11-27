import LeafhourCore

struct BookFeedText {
    let chinese: String
    let english: String

    init(_ chinese: String, _ english: String) {
        self.chinese = chinese
        self.english = english
    }

    func callAsFunction(_ language: InterfaceLanguage) -> String { language == .chinese ? chinese : english }
}

struct BookFeedCard: Identifiable {
    struct Example {
        let title: BookFeedText
        let result: BookFeedText
        var value: BookFeedText? = nil
        var symbol: String = "circle"
    }

    enum Form {
        case timeline(Example, Example)
        case comparison(Example, Example)
        case choice(Example, Example)
        case reflection([Example])
    }

    enum Theme { case paper, forest, sand, ink }

    let id: String
    let topic: BookFeedText
    let title: BookFeedText
    let summary: BookFeedText
    let form: Form
    let explanation: BookFeedText
    let distinction: BookFeedText
    let related: String
    var theme: Theme = .paper
}

enum BookFeedEditorial {
    static let title = BookFeedText("有限与无限的游戏", "Finite and Infinite Games")
    static let chapter = BookFeedText("第一章 · 两种游戏", "Chapter 1 · Two kinds of games")
    static let sourceLabel = BookFeedText("开篇 §1", "Opening §1")
    static let authorEssay = "https://jamescarse.com/books/finite-and-infinite-games/"

    static let cards: [BookFeedCard] = [
        BookFeedCard(
            id: "purpose", topic: .init("目的", "PURPOSE"),
            title: .init("赢了，然后呢？", "You won. Now what?"),
            summary: .init("终场哨响，比分定了。同一群人，还会有下周吗？",
                           "The final whistle settles the score. Will the same group show up next week?"),
            form: .timeline(
                .init(title: .init("终场", "Final whistle"), result: .init("赢球是这一局的目的。比分定下，比赛就结束了。", "Winning is the point of this match. The score settles it."), value: .init("2 : 1", "2 : 1"), symbol: "trophy"),
                .init(title: .init("下周", "Next week"), result: .init("大家还愿意一起踢，比记住今天谁赢更重要。", "What matters is whether people still want to play together."), value: .init("还来吗？", "Playing again?"), symbol: "calendar.badge.clock")),
            explanation: .init("卡斯在开篇把游戏分成两种，依据是参与者想用游戏达到什么。终场哨可以完成一场比赛，但维持每周的活动需要照顾下一次还会参与的人。",
                               "Carse opens by distinguishing games by their purpose. A whistle can bring a match to a satisfying close. A weekly game continues only if people keep finding a reason to come back."),
            distinction: .init("这两种目的可以出现在同一次活动里。把比分记清楚，也可以让大家更愿意下次再来。",
                               "Both purposes can be present in the same afternoon. Keeping an honest score can be part of what makes people want to come back."),
            related: "levels", theme: .forest),
        BookFeedCard(
            id: "levels", topic: .init("比较", "COMPARE"),
            title: .init("同一场球，两种目的", "One match, two purposes"),
            summary: .init("把视线从眼前的比分移到下次见面，同一件事会有两种评价方式。",
                           "Move your attention from the score to the next time everyone meets. The same afternoon has two ways to go well."),
            form: .comparison(
                .init(title: .init("赢下今天", "Win today"), result: .init("终场时有人拿到冠军。衡量的是这一次的结果。", "A champion is named at the final whistle. The result settles this round."), symbol: "flag.checkered"),
                .init(title: .init("还有下次", "Play again"), result: .init("终场之后，大家还愿意来。衡量的是这件事能否继续。", "People still want to come next week. The measure is whether play can continue."), symbol: "person.2")),
            explanation: .init("一场精彩的比赛和一段持续的友谊可以同时存在。前者的成功在终场时就能判断，后者至少要看参与者能否继续一起玩。",
                               "An excellent match and a lasting friendship can coexist. The former has a result by the final whistle. The latter depends on what the participants can keep doing together."),
            distinction: .init("换一个观察尺度，不代表需要改变今天的比分。两种目的各有自己的判断。",
                               "Changing the scale of the question leaves today's score intact. Each purpose gives you a different way to judge what happened."),
            related: "rules"),
        BookFeedCard(
            id: "rules", topic: .init("情景选择", "THOUGHT EXPERIMENT"),
            title: .init("今天要改规则吗？", "Would you change the rules?"),
            summary: .init("周末约球，两个人临时没到。你会怎么安排今天这场？",
                           "Two players are missing from a weekly match. How would you handle today's game?"),
            form: .choice(
                .init(title: .init("等齐再踢", "Wait for everyone"), result: .init("原规则保住了双方约定的胜负标准。今天也可能因此踢不成。", "The agreed rules stay fair to both teams. You might miss the chance to play today."), symbol: "clock"),
                .init(title: .init("商量改成五人制", "Agree on five-a-side"), result: .init("大家同意后，今天还能继续踢。下次正式比赛可以照用原规则。", "With everyone on board, today's game can go ahead. A future tournament can keep its original rules."), symbol: "person.2")),
            explanation: .init("卡斯后来用规则的用途解释这个区别。需要判定胜负时，双方得认同事先形成的标准。希望继续参与时，情况变化后也需要一起调整标准。",
                               "Carse later explains the distinction through the role of rules. A result needs a standard everyone agreed to. Continuing to play sometimes needs a shared response when circumstances change."),
            distinction: .init("一人临时改规则去赢，和参与者协商如何继续玩，会带来很不同的后果。",
                               "Changing a rule to secure a win and agreeing together on a way to keep playing have different consequences."),
            related: "limits", theme: .sand),
        BookFeedCard(
            id: "limits", topic: .init("故事", "STORY"),
            title: .init("一场值得赢的比赛", "A match worth winning"),
            summary: .init("两个合唱团都想拿第一。颁奖结束以后，他们做了另一件事。",
                           "Both choirs want first place. After the prizes are handed out, something else happens."),
            form: .timeline(
                .init(title: .init("赛场上", "On stage"), result: .init("双方认真备赛，由评委选出这一届冠军。", "Both choirs prepare seriously. The judges name a winner."), value: .init("争第一", "First place"), symbol: "music.mic"),
                .init(title: .init("赛场外", "Afterwards"), result: .init("他们交换排练方法，还约好一起组织下一季。", "They share rehearsal techniques and plan next season together."), value: .init("办下一季", "Next season"), symbol: "music.note.list")),
            explanation: .init("这场比赛有明确的赢家，但两个团体还在共同扩大可以参加演出的机会。同一场比赛因此可以服务于比赛以外的事。",
                               "The contest names a clear winner. The two choirs can still work together to create more chances to perform. The contest can serve a purpose that lasts past its result."),
            distinction: .init("一个值得警惕的信号是，这次夺冠让原来愿意参与的人放弃下次。你可以用它来判断眼前的胜利对接下来意味着什么。",
                               "Notice when securing the result drives people away from the next round. That tells you something about what this victory costs."),
            related: "conditions", theme: .ink),
        BookFeedCard(
            id: "conditions", topic: .init("关系", "CONDITIONS"),
            title: .init("让下一场还有人来", "Make the next game possible"),
            summary: .init("把下一场排进日历，只是写下一个日期。有人教新手，有人把机会留给后到的人，活动才具备继续的条件。",
                           "Putting another match on the calendar gives it a date. Teaching newcomers and making room for more people give it a chance to happen."),
            form: .comparison(
                .init(title: .init("只约老队员", "Invite the regulars"), result: .init("组织起来很快。但有人搬走或退出，人数就会越来越少。", "It's easy to organize. If regulars move away or quit, the group gets smaller."), symbol: "person.2"),
                .init(title: .init("给新人留位置", "Make room for newcomers"), result: .init("这次多花一点时间带新人。以后有人退出，活动还有机会继续。", "Teaching someone new takes time today. The group has a better chance of lasting when people leave."), symbol: "person.badge.plus")),
            explanation: .init("卡斯把继续玩理解为一种要共同维持的可能。活动能容纳新人、回应意外，参与者就有机会在变化中把它延续下去。",
                               "For Carse, continuing is a possibility people sustain together. Making room for newcomers and responding to surprises can keep that possibility open."),
            distinction: .init("次数很多仍可能由同一个冠军目标决定。问问自己，谁能加入，结果之后还有哪些可能。",
                               "A long series can still be organized around one championship. Ask who can join and what remains possible once the result is settled."),
            related: "transfer"),
        BookFeedCard(
            id: "transfer", topic: .init("想一想", "REFLECT"),
            title: .init("达到之后，你还希望什么继续？", "What should continue once you get there?"),
            summary: .init("挑一件最近在做的事。想一想，好结果之后你还想把什么留住？",
                           "Pick something you've been working on. What would you want to keep once you reach the goal?"),
            form: .reflection([
                .init(title: .init("学语言", "Learning a language"), result: .init("考试结束以后，你想继续用这门语言和谁聊什么？", "After the exam, who would you like to talk to and what would you talk about?"), symbol: "bubble.left.and.bubble.right"),
                .init(title: .init("做项目", "Working on a project"), result: .init("交付以后，你希望团队还愿意一起解决什么问题？", "After shipping, what problem do you want the team to still be willing to solve together?"), symbol: "square.stack"),
                .init(title: .init("一起运动", "Exercising together"), result: .init("达到这个月的目标后，什么会让你们下个月还想一起练？", "After reaching this month's goal, what would bring you back together next month?"), symbol: "figure.run")
            ]),
            explanation: .init("用自己的例子，把目标结束的那一刻和结束后想继续的事都说清楚。这个练习也让你检查眼前做的选择是否照顾到了两者。",
                               "Use your own example to name both the moment a goal is met and what you hope goes on afterwards. Then ask which of your current choices supports each one."),
            distinction: .init("这个提问由 Leafhour 编写，你可以带着它返回开篇，看看卡斯的区分在哪些地方适用。",
                               "This prompt is written by Leafhour. Take it back to the opening and see where Carse's distinction helps you understand your example."),
            related: "purpose")
    ]
}
