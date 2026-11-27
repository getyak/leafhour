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
    }

    enum Form {
        case essay
        case comparison(Example, Example)
        case choice(Example, Example)
    }

    let id: String
    let topic: BookFeedText
    let title: BookFeedText
    let summary: BookFeedText
    let form: Form
    let explanation: BookFeedText
    let distinction: BookFeedText
    let related: String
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
            summary: .init("一场决赛为了分出胜负。一群朋友每周约球，还希望下周大家愿意再来。同样是踢球，两种目的会改变你这一场怎么玩。",
                           "A final is played to decide a winner. Friends who meet for football want everyone to turn up again next week. Those different aims change how you play."),
            form: .essay,
            explanation: .init("卡斯在开篇把游戏分成两种，依据是参与者想用游戏达到什么。终场哨可以完成一场比赛，但维持每周的活动需要照顾下一次还会参与的人。",
                               "Carse opens by distinguishing games by their purpose. A whistle can bring a match to a satisfying close. A weekly game continues only if people keep finding a reason to come back."),
            distinction: .init("这两种目的可以出现在同一次活动里。把比分记清楚，也可以让大家更愿意下次再来。",
                               "Both purposes can be present in the same afternoon. Keeping an honest score can be part of what makes people want to come back."),
            related: "levels"),
        BookFeedCard(
            id: "levels", topic: .init("比较", "COMPARE"),
            title: .init("同一场球，两种目的", "One match, two purposes"),
            summary: .init("把视线从眼前的比分移到下次见面，同一件事会有两种评价方式。",
                           "Move your attention from the score to the next time everyone meets. The same afternoon has two ways to go well."),
            form: .comparison(
                .init(title: .init("赢下今天", "Win today"), result: .init("终场时有人拿到冠军。", "The final whistle settles who won.")),
                .init(title: .init("还有下次", "Play again"), result: .init("下周大家仍愿意来。", "People still want to come next week."))),
            explanation: .init("一场精彩的比赛和一段持续的友谊可以同时存在。前者的成功在终场时就能判断，后者至少要看参与者能否继续一起玩。",
                               "An excellent match and a lasting friendship can coexist. The former has a result by the final whistle. The latter depends on what the participants can keep doing together."),
            distinction: .init("换一个观察尺度，不代表需要改变今天的比分。两种目的各有自己的判断。",
                               "Changing the scale of the question leaves today's score intact. Each purpose gives you a different way to judge what happened."),
            related: "rules"),
        BookFeedCard(
            id: "rules", topic: .init("情景选择", "THOUGHT EXPERIMENT"),
            title: .init("今天要改规则吗？", "Would you change the rules?"),
            summary: .init("少了两个人。决赛临时换规则会影响输赢的公平。朋友约球可以商量换成五人制，让来的人都能玩。",
                           "Two players are missing. A last-minute change can make a final unfair. At a weekly meetup, switching to five-a-side might let everyone play."),
            form: .choice(
                .init(title: .init("按原规则", "Keep the rules"), result: .init("在正式比赛里，赛前承诺的规则让胜负有共同标准。", "For a final, agreed rules give both sides a common standard for the result.")),
                .init(title: .init("商量改规则", "Agree on a change"), result: .init("在每周约球中，先问大家能否接受，再用调整保住共同参与。", "For a weekly game, ask the group first. A change can preserve a chance to play together."))),
            explanation: .init("卡斯后来用规则的用途解释这个区别。需要判定胜负时，双方得认同事先形成的标准。希望继续参与时，情况变化后也需要一起调整标准。",
                               "Carse later explains the distinction through the role of rules. A result needs a standard everyone agreed to. Continuing to play sometimes needs a shared response when circumstances change."),
            distinction: .init("一人临时改规则去赢，和参与者协商如何继续玩，会带来很不同的后果。",
                               "Changing a rule to secure a win and agreeing together on a way to keep playing have different consequences."),
            related: "limits"),
        BookFeedCard(
            id: "limits", topic: .init("故事", "STORY"),
            title: .init("一场值得赢的比赛", "A match worth winning"),
            summary: .init("两个合唱团在比赛中争第一。赛后，他们交换排练方法，还约好一起办下一季。认真争胜，也能留住继续合作的条件。",
                           "Two choirs compete for first place. After the contest they share rehearsal techniques and help organize next season. Trying hard to win can coexist with keeping a partnership alive."),
            form: .essay,
            explanation: .init("这场比赛有明确的赢家，但两个团体还在共同扩大可以参加演出的机会。同一场比赛因此可以服务于比赛以外的事。",
                               "The contest names a clear winner. The two choirs can still work together to create more chances to perform. The contest can serve a purpose that lasts past its result."),
            distinction: .init("一个值得警惕的信号是，这次夺冠让原来愿意参与的人放弃下次。你可以用它来判断眼前的胜利对接下来意味着什么。",
                               "Notice when securing the result drives people away from the next round. That tells you something about what this victory costs."),
            related: "conditions"),
        BookFeedCard(
            id: "conditions", topic: .init("关系", "CONDITIONS"),
            title: .init("让下一场还有人来", "Make the next game possible"),
            summary: .init("把下一场排进日历，只是写下一个日期。有人教新手，有人把机会留给后到的人，活动才具备继续的条件。",
                           "Putting another match on the calendar gives it a date. Teaching newcomers and making room for more people give it a chance to happen."),
            form: .comparison(
                .init(title: .init("这一局", "This round"), result: .init("比分、终点和结果。", "Score, finish, result.")),
                .init(title: .init("下一局", "Next round"), result: .init("愿意来的人和参与机会。", "People who want to play and room for them to join."))),
            explanation: .init("卡斯把继续玩理解为一种要共同维持的可能。活动能容纳新人、回应意外，参与者就有机会在变化中把它延续下去。",
                               "For Carse, continuing is a possibility people sustain together. Making room for newcomers and responding to surprises can keep that possibility open."),
            distinction: .init("次数很多仍可能由同一个冠军目标决定。问问自己，谁能加入，结果之后还有哪些可能。",
                               "A long series can still be organized around one championship. Ask who can join and what remains possible once the result is settled."),
            related: "transfer"),
        BookFeedCard(
            id: "transfer", topic: .init("想一想", "REFLECT"),
            title: .init("达到之后，你还希望什么继续？", "What should continue once you get there?"),
            summary: .init("想一个你在努力达到的目标。比如通过一次语言考试。成绩能说明这次考得怎么样，能和别人谈你在乎的事，又是一个值得继续的理由。",
                           "Think of a goal you are working toward, like passing a language exam. The result tells you how you did that day. Being able to talk with people about what matters gives you a reason to keep learning."),
            form: .essay,
            explanation: .init("用自己的例子，把目标结束的那一刻和结束后想继续的事都说清楚。这个练习也让你检查眼前做的选择是否照顾到了两者。",
                               "Use your own example to name both the moment a goal is met and what you hope goes on afterwards. Then ask which of your current choices supports each one."),
            distinction: .init("这个提问由 Leafhour 编写，你可以带着它返回开篇，看看卡斯的区分在哪些地方适用。",
                               "This prompt is written by Leafhour. Take it back to the opening and see where Carse's distinction helps you understand your example."),
            related: "purpose")
    ]
}
