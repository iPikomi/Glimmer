import FrameCore

extension JMSource: DailyRankingProviding {
    public var dailyRanking: ListQuery { JMLists.ranking(title: "日排行", order: "mv_t") }
}
