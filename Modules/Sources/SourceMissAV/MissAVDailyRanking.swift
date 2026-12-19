import FrameCore

extension MissAVSource: DailyRankingProviding {
    public var dailyRanking: ListQuery { ListQuery(id: "today-hot", title: "今日热门") }
}
