import FrameCore

extension HanimeSource: DailyRankingProviding {
    public var dailyRanking: ListQuery { HanimeFilters.catalog[0] }
}
