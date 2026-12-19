import Foundation
import SwiftData

/// One answer path for Siri, Spotlight, Shortcuts, widgets, and the Ask panel.
/// Expense totals come from `VehicleCostSnapshotLoader` and the forecast from `MonthCostForecastLoader`,
/// so every surface shows the same number as Stats. All reads run off the main actor.
actor MilehoundQueryEngine {
    @MainActor static let shared = MilehoundQueryEngine(container: AppServices.modelContainer)

    private let container: ModelContainer
    private var costLoader: VehicleCostSnapshotLoader?
    private var forecastLoader: MonthCostForecastLoader?
    private var worker: MilehoundQueryWorker?
    /// Loaders cache by store version; a fresh value per question keeps answers current.
    private var revision = 0

    init(container: ModelContainer) {
        self.container = container
    }

    func answer(_ query: MilehoundQuery, now: Date = Date(), calendar: Calendar = .current) async -> MilehoundQueryAnswer {
        revision &+= 1
        let worker = resolvedWorker()
        var query = query
        if query.topic.ignoresPeriod { query.month = nil }
        if !query.topic.isTripTopic { query.tripScope = .all }
        let interval = query.interval(now: now, calendar: calendar)
        var answer = MilehoundQueryAnswer(query: query)
        answer.vehicleName = await worker.vehicleName(for: query.vehicleID)

        switch query.topic {
        case .distance, .tripCount, .tripCost:
            let totals = await worker.tripTotals(in: interval, vehicleID: query.vehicleID, scope: query.tripScope)
            answer.scopeBasis = totals.basis
            guard totals.tripCount > 0 else { return answer }
            switch query.topic {
            case .distance:
                answer.primary = .distance(meters: totals.meters)
                answer.secondary = .count(totals.tripCount)
            case .tripCount:
                answer.primary = .count(totals.tripCount)
                answer.secondary = .distance(meters: totals.meters)
            default:
                // No fuel price or consumption yet: trips exist but cost cannot be estimated.
                guard totals.fuelCost > 0 else {
                    answer.needsSetup = true
                    return answer
                }
                answer.primary = .currency(totals.fuelCost)
                answer.secondary = .count(totals.tripCount)
                answer.tertiary = .distance(meters: totals.meters)
            }

        case .expenseTotal:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            guard snapshot.total > 0 else { return answer }
            answer.primary = .currency(snapshot.total)
            answer.rows = categoryRows(snapshot.categoryBreakdown, total: snapshot.total, limit: 3)

        case .expenseByCategory:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            guard snapshot.total > 0 else { return answer }
            if let category = query.expenseCategory {
                let amount = snapshot.categoryBreakdown.first { $0.category == category }?.amount ?? 0
                answer.primary = .currency(amount)
                answer.secondary = .percent(amount / snapshot.total * 100)
            } else {
                answer.primary = .currency(snapshot.total)
                answer.rows = categoryRows(snapshot.categoryBreakdown, total: snapshot.total, limit: nil)
            }

        case .expenseCategoryShare:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            guard snapshot.total > 0 else { return answer }
            let category = query.expenseCategory ?? .fuel
            let amount = snapshot.categoryBreakdown.first { $0.category == category }?.amount ?? 0
            answer.query.expenseCategoryRaw = category.rawValue
            answer.primary = .percent(amount / snapshot.total * 100)
            answer.secondary = .currency(amount)

        case .fuelSpend:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            let fuel = snapshot.categoryBreakdown.first { $0.category == .fuel }?.amount ?? 0
            guard fuel > 0 else { return answer }
            answer.primary = .currency(fuel)
            let litres = await worker.fuelVolume(in: interval, vehicleID: query.vehicleID)
            if litres > 0 { answer.secondary = .volume(litres) }

        case .costPerKm:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            let totals = await worker.distance(in: interval, vehicleID: query.vehicleID)
            let km = totals.meters / 1_000
            guard snapshot.total > 0, km >= 1 else { return answer }
            answer.primary = .currencyPerKm(snapshot.total / km)
            answer.secondary = .distance(meters: totals.meters)

        case .compareToPreviousPeriod:
            let previous = query.previousInterval(now: now, calendar: calendar)
            let snapshot = await costSnapshot(interval, compare: previous, vehicleID: query.vehicleID)
            guard snapshot.total > 0 || snapshot.previousTotal > 0 else { return answer }
            answer.primary = .currency(snapshot.total)
            answer.secondary = .currency(snapshot.previousTotal)
            if snapshot.previousTotal > 0 {
                let change = (snapshot.total - snapshot.previousTotal) / snapshot.previousTotal * 100
                answer.rows = [Row(id: "change", label: .date(previous?.start ?? interval.start), value: .percent(change), share: nil)]
            }

        case .topCategory:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: query.vehicleID)
            guard let top = snapshot.categoryBreakdown.first, snapshot.total > 0 else { return answer }
            answer.primary = .currency(top.amount)
            answer.secondary = .percent(top.amount / snapshot.total * 100)
            answer.query.expenseCategoryRaw = top.category?.rawValue
            answer.rows = categoryRows([top], total: snapshot.total, limit: 1)

        case .monthForecast:
            let loader = resolvedForecastLoader()
            let forecast = await loader.forecast(
                for: MonthCostForecastRequest(storeVersion: revision, selectedVehicleID: query.vehicleID, now: now)
            )
            guard forecast.projectedTotal > 0 else { return answer }
            answer.primary = .currency(forecast.projectedTotal)
            if forecast.previousMonthTotal > 0 { answer.secondary = .currency(forecast.previousMonthTotal) }

        case .expenseByVehicle:
            let snapshot = await costSnapshot(interval, compare: nil, vehicleID: nil)
            guard snapshot.total > 0 else { return answer }
            answer.primary = .currency(snapshot.total)
            answer.rows = snapshot.vehicleBreakdown.map { share in
                Row(id: share.id, label: .vehicle(share.storedName), value: .currency(share.amount), share: share.amount / snapshot.total)
            }

        case .averageMonthlySpend:
            let period: MilehoundQueryPeriod = query.month != nil || [.today, .thisWeek, .thisMonth, .lastMonth].contains(query.period)
                ? .thisYear : query.period
            answer.query.period = period
            answer.query.month = nil
            let window = period.interval(now: now, calendar: calendar)
            let snapshot = await costSnapshot(window, compare: nil, vehicleID: query.vehicleID)
            guard snapshot.total > 0 else { return answer }
            let first = snapshot.months.first?.monthStart
            let months = period.elapsedMonths(now: now, firstRecord: first, calendar: calendar)
            answer.primary = .currency(snapshot.total / Double(months))
            answer.secondary = .count(months)

        case .upcomingInstallments:
            let upcoming = await worker.upcomingInstallments(after: now, vehicleID: query.vehicleID)
            guard !upcoming.isEmpty else { return answer }
            answer.primary = .currency(upcoming.reduce(0) { $0 + $1.amount })
            answer.secondary = .count(upcoming.count)
            answer.rows = upcoming.prefix(3).enumerated().map { index, item in
                Row(id: "installment-\(index)", label: .month(item.date), value: .currency(item.amount), share: nil)
            }

        case .lastFillUp:
            guard let fill = await worker.lastFillUp(vehicleID: query.vehicleID) else { return answer }
            answer.primary = .currency(fill.amount)
            if let volume = fill.volume { answer.secondary = .volume(volume) }
            answer.rows = [Row(id: "date", label: .date(fill.date), value: .date(fill.date), share: nil)]

        case .nextService:
            guard let due = await worker.nextDue(vehicleID: query.vehicleID, now: now) else {
                answer.needsSetup = true
                return answer
            }
            answer.vehicleName = answer.vehicleName ?? due.vehicleName
            if let date = due.dueDate {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
                answer.primary = .days(days)
                answer.rows = [Row(id: due.id.uuidString, label: .schedule(due.title), value: .date(date), share: nil)]
            } else if let kmLeft = due.kmLeft {
                answer.primary = .kilometres(Double(kmLeft))
                answer.rows = [Row(id: due.id.uuidString, label: .schedule(due.title), value: .kilometres(Double(kmLeft)), share: nil)]
            }

        case .fuelRange:
            guard let insight = await worker.fuelInsight(vehicleID: query.vehicleID), let level = insight.level else {
                answer.needsSetup = true
                return answer
            }
            answer.vehicleName = insight.vehicleName
            answer.primary = level.rangeKm.map { .kilometres($0) }
            answer.secondary = .volume(level.litres)
            answer.rows = [Row(id: "tank", label: .date(level.lastFullFill), value: .percent(level.fraction * 100), share: level.fraction)]
        }
        return answer
    }

    /// Tank level and calibration deviation for the vehicle fuel card.
    func fuelInsight(vehicleID: UUID) async -> VehicleFuelInsight? {
        await resolvedWorker().fuelInsight(vehicleID: vehicleID)
    }

    private typealias Row = MilehoundQueryAnswer.Row

    private func categoryRows(_ breakdown: [VehicleCategoryCost], total: Double, limit: Int?) -> [Row] {
        let rows = breakdown.compactMap { item -> Row? in
            guard let category = item.category else { return nil }
            return Row(id: category.rawValue, label: .category(category.rawValue), value: .currency(item.amount), share: item.amount / total)
        }
        guard let limit else { return rows }
        return Array(rows.prefix(limit))
    }

    private func costSnapshot(_ interval: DateInterval, compare: DateInterval?, vehicleID: UUID?) async -> VehicleCostSnapshot {
        let loader = resolvedCostLoader()
        let request = VehicleCostSnapshotRequest(
            storeVersion: revision,
            periodStart: interval.start,
            periodEnd: interval.end,
            selectedVehicleID: vehicleID,
            compareStart: compare?.start,
            compareEnd: compare?.end
        )
        return await loader.snapshot(for: request)
    }

    private func resolvedWorker() -> MilehoundQueryWorker {
        if let worker { return worker }
        let created = MilehoundQueryWorker(modelContainer: container)
        worker = created
        return created
    }

    private func resolvedCostLoader() -> VehicleCostSnapshotLoader {
        if let costLoader { return costLoader }
        let created = VehicleCostSnapshotLoader(modelContainer: container)
        costLoader = created
        return created
    }

    private func resolvedForecastLoader() -> MonthCostForecastLoader {
        if let forecastLoader { return forecastLoader }
        let created = MonthCostForecastLoader(modelContainer: container)
        forecastLoader = created
        return created
    }
}

struct VehicleFuelInsight: Sendable, Equatable {
    var vehicleName: String
    /// Nil until the vehicle has a tank size and one full fill.
    var level: FuelTankLevel?
    /// Recent measured fill-up intervals vs. the trip estimate, in percent. Nil below three full fills.
    var deviationPercent: Double?
    var deviationIntervalCount: Int
    /// Tank size missing: estimated litres burned since the last full fill.
    var consumedSinceFullLitres: Double?
    var lastFullFill: Date?
    var hasTankCapacity: Bool
}

/// Store reads the loaders do not cover: rollup distance, fills, installments, care, tank.
@ModelActor
actor MilehoundQueryWorker {
    struct DistanceTotals: Sendable, Equatable {
        var meters: Double
        var tripCount: Int
    }

    struct TripTotals: Sendable, Equatable {
        var meters: Double = 0
        var tripCount = 0
        var fuelCost: Double = 0
        var basis: MilehoundScopeBasis?
    }

    struct Installment: Sendable, Equatable {
        var date: Date
        var amount: Double
    }

    struct FillUp: Sendable, Equatable {
        var date: Date
        var amount: Double
        var volume: Double?
    }


    func vehicleName(for vehicleID: UUID?) -> String? {
        guard let vehicleID else { return nil }
        return VehicleResolver.vehicle(withID: vehicleID, in: modelContext)?.name
    }

    func distance(in interval: DateInterval, vehicleID: UUID?) -> DistanceTotals {
        let totals = rollupTotals(in: interval, vehicleID: vehicleID, categoryID: nil)
        return DistanceTotals(meters: totals.meters, tripCount: totals.tripCount)
    }

    /// Distance, trip count, and estimated fuel cost for the trips a scope selects.
    func tripTotals(in interval: DateInterval, vehicleID: UUID?, scope: MilehoundTripScope) -> TripTotals {
        switch scope {
        case .all:
            return rollupTotals(in: interval, vehicleID: vehicleID, categoryID: nil)
        case .category(let key):
            return rollupTotals(in: interval, vehicleID: vehicleID, categoryID: key)
        case .commute:
            guard let anchors = CommuteAnchors.saved(in: modelContext) else {
                var totals = rollupTotals(in: interval, vehicleID: vehicleID, categoryID: BuiltInCategory.businessID.uuidString)
                totals.basis = .businessCategory
                return totals
            }
            return commuteTotals(in: interval, vehicleID: vehicleID, anchors: anchors)
        }
    }

    /// Day rollups: the same totals Stats reads, at the cost of a few rows per day.
    private func rollupTotals(in interval: DateInterval, vehicleID: UUID?, categoryID: String?) -> TripTotals {
        let start = interval.start
        let end = interval.end
        let descriptor: FetchDescriptor<TripDailyRollup>
        if let categoryID {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.dayStart >= start && $0.dayStart < end && $0.categoryID == categoryID })
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.dayStart >= start && $0.dayStart < end })
        }
        let key = vehicleID.map { TripDailyRollup.vehicleKey(for: $0) }
        var totals = TripTotals()
        for row in (try? modelContext.fetch(descriptor)) ?? [] where key == nil || row.vehicleKey == key {
            totals.meters += row.distanceMeters
            totals.tripCount += row.tripCount
            totals.fuelCost += row.estimatedFuelCost
        }
        return totals
    }

    /// Home ↔ Work trips. Reads stored endpoints only; route points are never loaded.
    private func commuteTotals(in interval: DateInterval, vehicleID: UUID?, anchors: CommuteAnchors) -> TripTotals {
        let start = interval.start
        let end = interval.end
        var descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= start && $0.startedAt < end }
        )
        descriptor.propertiesToFetch = [
            \.startedAt, \.endedAt, \.distanceMeters, \.vehicleID, \.estimatedFuelCost,
            \.startLatitude, \.startLongitude, \.endLatitude, \.endLongitude,
            \.startPlaceName, \.endPlaceName,
        ]
        var totals = TripTotals(basis: .savedPlaces)
        for trip in (try? modelContext.fetch(descriptor)) ?? [] where vehicleID == nil || trip.vehicleID == vehicleID {
            guard anchors.isCommute(
                start: .init(latitude: trip.startLatitude, longitude: trip.startLongitude, placeName: trip.startPlaceName),
                end: .init(latitude: trip.endLatitude, longitude: trip.endLongitude, placeName: trip.endPlaceName)
            ) else { continue }
            totals.meters += trip.distanceMeters
            totals.tripCount += 1
            totals.fuelCost += StatsViewModel.fuelCost(for: trip)
        }
        return totals
    }

    func fuelVolume(in interval: DateInterval, vehicleID: UUID?) -> Double {
        fuelExpenses(from: interval.start, to: interval.end, vehicleID: vehicleID)
            .compactMap(\.fuelVolume)
            .reduce(0, +)
    }

    func upcomingInstallments(after now: Date, vehicleID: UUID?) -> [Installment] {
        let descriptor = FetchDescriptor<VehicleExpense>(
            predicate: #Predicate { $0.installmentGroupID != nil && $0.occurredAt > now },
            sortBy: [SortDescriptor(\.occurredAt, order: .forward)]
        )
        return ((try? modelContext.fetch(descriptor)) ?? [])
            .filter { vehicleID == nil || $0.vehicle?.id == vehicleID }
            .map { Installment(date: $0.occurredAt, amount: $0.amount) }
    }

    func lastFillUp(vehicleID: UUID?) -> FillUp? {
        let fuelRaw = VehicleExpenseCategory.fuel.rawValue
        var descriptor = FetchDescriptor<VehicleExpense>(
            predicate: #Predicate { $0.categoryRaw == fuelRaw },
            sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]
        )
        descriptor.fetchLimit = vehicleID == nil ? 1 : 64
        let match = ((try? modelContext.fetch(descriptor)) ?? []).first { vehicleID == nil || $0.vehicle?.id == vehicleID }
        return match.map { FillUp(date: $0.occurredAt, amount: $0.amount, volume: $0.fuelVolume) }
    }

    func nextDue(vehicleID: UUID?, now: Date) -> VehicleDueItem? {
        let schedules = (try? modelContext.fetch(FetchDescriptor<VehicleSchedule>())) ?? []
        return VehicleCareDueCalculator.dueItems(from: schedules, today: now)
            .first { vehicleID == nil || $0.vehicleID == vehicleID }
    }

    func fuelInsight(vehicleID: UUID?) -> VehicleFuelInsight? {
        guard let vehicle = resolvedVehicle(vehicleID), vehicle.fuelType != .electric else { return nil }
        let records = FillUpIntervalCalibrator.records(vehicleID: vehicle.id, in: modelContext)
        let intervals = FillUpIntervalCalibrator.intervals(fills: records.fills, trips: records.trips)
        let level = FuelTankLevelEstimator.estimate(
            capacity: vehicle.fuelTankCapacityLitres,
            fills: records.fills,
            trips: records.trips,
            consumptionPer100: vehicle.consumption,
            intervals: intervals
        )
        let deviation = FillUpIntervalCalibrator.recentDeviation(intervals)
        let consumed = level == nil
            ? FuelTankLevelEstimator.consumedSinceLastFull(
                fills: records.fills,
                trips: records.trips,
                consumptionPer100: vehicle.consumption,
                intervals: intervals
            )
            : nil
        return VehicleFuelInsight(
            vehicleName: vehicle.name,
            level: level,
            deviationPercent: deviation?.percent,
            deviationIntervalCount: deviation?.intervalCount ?? 0,
            consumedSinceFullLitres: consumed?.litres,
            lastFullFill: level?.lastFullFill ?? consumed?.since,
            hasTankCapacity: vehicle.fuelTankCapacityLitres != nil
        )
    }

    /// Named vehicle, else the default one, else the only one.
    private func resolvedVehicle(_ vehicleID: UUID?) -> VehicleProfile? {
        if let vehicleID { return VehicleResolver.vehicle(withID: vehicleID, in: modelContext) }
        let vehicles = (try? modelContext.fetch(FetchDescriptor<VehicleProfile>())) ?? []
        return vehicles.first(where: \.isDefault) ?? (vehicles.count == 1 ? vehicles.first : nil)
    }

    private func fuelExpenses(from start: Date, to end: Date, vehicleID: UUID?) -> [VehicleExpense] {
        let fuelRaw = VehicleExpenseCategory.fuel.rawValue
        let descriptor = FetchDescriptor<VehicleExpense>(
            predicate: #Predicate { $0.categoryRaw == fuelRaw && $0.occurredAt >= start && $0.occurredAt < end }
        )
        return ((try? modelContext.fetch(descriptor)) ?? []).filter { vehicleID == nil || $0.vehicle?.id == vehicleID }
    }
}
