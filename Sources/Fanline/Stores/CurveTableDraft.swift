import Foundation
import Observation
import FanlineCore

struct CurveTableRowDraft: Identifiable, Equatable {
    let id: UUID
    var temperatureText: String
    var rpmText: String
    fileprivate var originalTemperatureText: String
    fileprivate var originalRPMText: String
    var temperatureError: String?
    var rpmError: String?
}

struct CurveTableNewPointDraft: Equatable {
    let id: UUID
    var temperatureText = ""
    var rpmText = ""
    var temperatureError: String?
    var rpmError: String?
}

/// Owns uncommitted table input independently of AppStore selection state.
@MainActor @Observable final class CurveTableDraft {
    private(set) var profileID: UUID?
    private(set) var temperatureUnit: TemperatureUnit = .celsius
    private(set) var rows: [CurveTableRowDraft] = []
    var newPoint: CurveTableNewPointDraft?
    var summaryError: String?

    func synchronize(with store: AppStore) {
        guard let profile = store.profiles.first(where: { $0.id == store.selectedProfileID }) else { return }
        if profileID == profile.id {
            guard !hasUncommittedInput else { return }
        }
        load(profile, unit: store.preferences.temperatureUnit)
    }

    func temperatureUnitChanged(in store: AppStore) {
        guard profileID == store.selectedProfileID,
              let profile = store.profiles.first(where: { $0.id == profileID }) else { return }
        if hasUncommittedInput {
            _ = commit(in: store)
        } else {
            load(profile, unit: store.preferences.temperatureUnit)
        }
    }

    private var hasUncommittedInput: Bool {
        rows.contains { $0.temperatureText != $0.originalTemperatureText || $0.rpmText != $0.originalRPMText }
            || newPoint.map {
                !$0.temperatureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !$0.rpmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } == true
    }

    func row(id: UUID) -> CurveTableRowDraft? { rows.first { $0.id == id } }

    func setTemperature(_ text: String, for id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].temperatureText = text
        rows[index].temperatureError = nil
        summaryError = nil
    }

    func setRPM(_ text: String, for id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].rpmText = text
        rows[index].rpmError = nil
        summaryError = nil
    }

    func beginAdding() {
        guard newPoint == nil else { return }
        newPoint = CurveTableNewPointDraft(id: UUID())
        summaryError = nil
    }

    func setNewTemperature(_ text: String) {
        guard newPoint != nil else { return }
        newPoint?.temperatureText = text
        newPoint?.temperatureError = nil
        summaryError = nil
    }

    func setNewRPM(_ text: String) {
        guard newPoint != nil else { return }
        newPoint?.rpmText = text
        newPoint?.rpmError = nil
        summaryError = nil
    }

    func cancelAdding() {
        newPoint = nil
        summaryError = nil
    }

    /// Commits every pending field as one validated profile update. A wholly
    /// blank add row is an unsubmitted intention and may be discarded; a
    /// partially filled row is kept and reported inline.
    @discardableResult
    func commit(in store: AppStore, discardEmptyNewPoint: Bool = true) -> Bool {
        guard let targetID = profileID,
              let profile = store.profiles.first(where: { $0.id == targetID }) else {
            summaryError = L10n.tr("This profile no longer exists.")
            return false
        }
        clearErrors()
        var points = profile.points
        var hasChanges = false
        var hasInputError = false

        for row in rows {
            guard let index = points.firstIndex(where: { $0.id == row.id }) else {
                setRowError("This point no longer exists.", id: row.id, temperature: true, rpm: true)
                hasInputError = true
                continue
            }
            if row.temperatureText != row.originalTemperatureText {
                if let value = number(from: row.temperatureText), value.isFinite {
                    points[index].temperature = temperatureUnit.celsius(value)
                    hasChanges = true
                } else {
                    setRowError("Enter a valid number.", id: row.id, temperature: true)
                    hasInputError = true
                }
            }
            if row.rpmText != row.originalRPMText {
                if let value = number(from: row.rpmText), value.isFinite {
                    points[index].rpm = value
                    hasChanges = true
                } else {
                    setRowError("Enter a valid number.", id: row.id, rpm: true)
                    hasInputError = true
                }
            }
        }

        if let pending = newPoint {
            let isTemperatureBlank = pending.temperatureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let isRPMBlank = pending.rpmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isTemperatureBlank && isRPMBlank && discardEmptyNewPoint {
                newPoint = nil
            } else {
                guard let displayedTemperature = number(from: pending.temperatureText), displayedTemperature.isFinite else {
                    newPoint?.temperatureError = L10n.tr("Enter a valid number.")
                    hasInputError = true
                    if isRPMBlank { newPoint?.rpmError = L10n.tr("Enter a valid number.") }
                    return false
                }
                guard let rpm = number(from: pending.rpmText), rpm.isFinite else {
                    newPoint?.rpmError = L10n.tr("Enter a valid number.")
                    hasInputError = true
                    if isTemperatureBlank { newPoint?.temperatureError = L10n.tr("Enter a valid number.") }
                    return false
                }
                let celsiusTemperature = temperatureUnit.celsius(displayedTemperature)
                guard (20...110).contains(celsiusTemperature) else {
                    newPoint?.temperatureError = temperatureRangeError()
                    return false
                }
                guard points.count < 12 else {
                    summaryError = L10n.tr("A profile must contain between 2 and 12 points.")
                    newPoint?.temperatureError = summaryError
                    return false
                }
                let insertionIndex = points.firstIndex(where: { $0.temperature > celsiusTemperature }) ?? points.endIndex
                let previous = insertionIndex > points.startIndex ? points[points.index(before: insertionIndex)] : nil
                let next = insertionIndex < points.endIndex ? points[insertionIndex] : nil
                guard previous.map({ celsiusTemperature > $0.temperature }) ?? true,
                      next.map({ celsiusTemperature < $0.temperature }) ?? true else {
                    newPoint?.temperatureError = L10n.tr("Temperature must fall between neighboring points.")
                    return false
                }
                if let previous, rpm < previous.rpm {
                    newPoint?.rpmError = L10n.tr("RPM must be no lower than the preceding point.")
                    return false
                }
                if let next, rpm > next.rpm {
                    newPoint?.rpmError = L10n.tr("RPM must not exceed the following point.")
                    return false
                }
                let point = CurvePoint(
                    id: pending.id,
                    temperature: celsiusTemperature,
                    rpm: rpm
                )
                points.insert(point, at: insertionIndex)
                hasChanges = true
            }
        }

        guard !hasInputError else { return false }
        do {
            let validated = try FanProfile(id: profile.id, name: profile.name, points: points).validated()
            if hasChanges {
                try store.replacePoints(validated.points, forProfileID: targetID)
            }
            guard let updated = store.profiles.first(where: { $0.id == targetID }) else {
                summaryError = L10n.tr("This profile no longer exists.")
                return false
            }
            load(updated, unit: store.preferences.temperatureUnit)
            return true
        } catch let error as FanProfile.ValidationError {
            show(error, points: points)
            return false
        } catch {
            summaryError = error.localizedDescription
            return false
        }
    }

    /// Deleting a row is allowed to discard that row's invalid text while
    /// committing edits to all other rows atomically.
    @discardableResult
    func removePoint(id: UUID, in store: AppStore) -> Bool {
        guard let targetID = profileID,
              let profile = store.profiles.first(where: { $0.id == targetID }),
              profile.points.contains(where: { $0.id == id }) else {
            summaryError = L10n.tr("This point no longer exists.")
            return false
        }
        guard profile.points.count > 2 else {
            summaryError = L10n.tr("A profile must contain between 2 and 12 points.")
            return false
        }
        if let pending = newPoint {
            let temperatureBlank = pending.temperatureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let rpmBlank = pending.rpmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !(temperatureBlank && rpmBlank) {
                summaryError = L10n.tr("Confirm or cancel the new point before removing another point.")
                return false
            }
        }
        clearErrors()
        var points = profile.points.filter { $0.id != id }
        var hasInputError = false

        for row in rows where row.id != id {
            guard let index = points.firstIndex(where: { $0.id == row.id }) else { continue }
            if row.temperatureText != row.originalTemperatureText {
                if let value = number(from: row.temperatureText), value.isFinite {
                    points[index].temperature = temperatureUnit.celsius(value)
                } else {
                    setRowError("Enter a valid number.", id: row.id, temperature: true)
                    hasInputError = true
                }
            }
            if row.rpmText != row.originalRPMText {
                if let value = number(from: row.rpmText), value.isFinite {
                    points[index].rpm = value
                } else {
                    setRowError("Enter a valid number.", id: row.id, rpm: true)
                    hasInputError = true
                }
            }
        }
        if let pending = newPoint {
            let temperatureBlank = pending.temperatureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let rpmBlank = pending.rpmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !(temperatureBlank && rpmBlank) {
                guard let temperature = number(from: pending.temperatureText), temperature.isFinite else {
                    newPoint?.temperatureError = L10n.tr("Enter a valid number.")
                    if rpmBlank { newPoint?.rpmError = L10n.tr("Enter a valid number.") }
                    return false
                }
                guard let rpm = number(from: pending.rpmText), rpm.isFinite else {
                    newPoint?.rpmError = L10n.tr("Enter a valid number.")
                    if temperatureBlank { newPoint?.temperatureError = L10n.tr("Enter a valid number.") }
                    return false
                }
                points.append(CurvePoint(id: pending.id, temperature: temperatureUnit.celsius(temperature), rpm: rpm))
                points.sort { $0.temperature < $1.temperature }
            }
        }
        guard !hasInputError else { return false }

        do {
            let validated = try FanProfile(id: profile.id, name: profile.name, points: points).validated()
            try store.replacePoints(validated.points, forProfileID: targetID)
            guard let updated = store.profiles.first(where: { $0.id == targetID }) else { return false }
            load(updated, unit: store.preferences.temperatureUnit)
            return true
        } catch let error as FanProfile.ValidationError {
            show(error, points: points)
            return false
        } catch {
            summaryError = error.localizedDescription
            return false
        }
    }

    private func load(_ profile: FanProfile, unit: TemperatureUnit) {
        profileID = profile.id
        temperatureUnit = unit
        rows = profile.points.map { point in
            let temperatureText = Self.display(point.temperature, unit: unit)
            let rpmText = Self.display(point.rpm)
            return CurveTableRowDraft(
                id: point.id,
                temperatureText: temperatureText,
                rpmText: rpmText,
                originalTemperatureText: temperatureText,
                originalRPMText: rpmText,
                temperatureError: nil,
                rpmError: nil
            )
        }
        newPoint = nil
        summaryError = nil
    }

    private func clearErrors() {
        summaryError = nil
        for index in rows.indices {
            rows[index].temperatureError = nil
            rows[index].rpmError = nil
        }
        if newPoint != nil {
            newPoint?.temperatureError = nil
            newPoint?.rpmError = nil
        }
    }

    private func setRowError(_ key: String, id: UUID, temperature: Bool = false, rpm: Bool = false) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else {
            summaryError = L10n.tr(key)
            return
        }
        let message = L10n.tr(key)
        if temperature { rows[index].temperatureError = message }
        if rpm { rows[index].rpmError = message }
    }

    private func show(_ error: FanProfile.ValidationError, points: [CurvePoint]) {
        func rowID(_ index: Int) -> UUID? { points.indices.contains(index) ? points[index].id : nil }
        switch error {
        case let .temperatureOutOfRange(index, _):
            guard let id = rowID(index) else { break }
            let message = temperatureRangeError()
            if newPoint?.id == id { newPoint?.temperatureError = message }
            else if let row = rows.first(where: { $0.id == id }) { setTemperatureError(row.id, message) }
        case let .temperatureNotStrictlyIncreasing(index, _, _):
            guard let id = rowID(index) else { break }
            let message = L10n.tr("Temperature must be greater than the previous row.")
            if newPoint?.id == id { newPoint?.temperatureError = message }
            else { setTemperatureError(id, message) }
        case let .rpmOutOfRange(index, _):
            guard let id = rowID(index) else { break }
            let message = L10n.tr("RPM must be between 0 and 10000.")
            if newPoint?.id == id { newPoint?.rpmError = message }
            else { setRPMError(id, message) }
        case let .rpmDecreases(index, _, _):
            guard let id = rowID(index) else { break }
            let message = L10n.tr("RPM must not be lower than the previous row.")
            if newPoint?.id == id { newPoint?.rpmError = message }
            else { setRPMError(id, message) }
        case let .nonFinitePoint(index):
            guard let id = rowID(index) else { break }
            if newPoint?.id == id {
                newPoint?.temperatureError = L10n.tr("Enter a valid number.")
                newPoint?.rpmError = L10n.tr("Enter a valid number.")
            } else {
                setRowError("Enter a valid number.", id: id, temperature: true, rpm: true)
            }
        case .pointCountOutOfRange:
            summaryError = L10n.tr("A profile must contain between 2 and 12 points.")
            newPoint?.temperatureError = summaryError
        case .nameEmpty, .nameTooLong, .duplicatePointID:
            summaryError = error.localizedDescription
        }
    }

    private func setTemperatureError(_ id: UUID, _ message: String) {
        if let index = rows.firstIndex(where: { $0.id == id }) { rows[index].temperatureError = message }
        else { newPoint?.temperatureError = message }
    }

    private func setRPMError(_ id: UUID, _ message: String) {
        if let index = rows.firstIndex(where: { $0.id == id }) { rows[index].rpmError = message }
        else { newPoint?.rpmError = message }
    }

    private func temperatureRangeError() -> String {
        let lower = Self.display(20, unit: temperatureUnit) + temperatureUnit.symbol
        let upper = Self.display(110, unit: temperatureUnit) + temperatureUnit.symbol
        return L10n.tr("Temperature must be between %@ and %@.", lower as NSString, upper as NSString)
    }

    private func number(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed)
    }

    private static func display(_ value: Double, unit: TemperatureUnit) -> String {
        display(unit.display(value))
    }

    private static func display(_ value: Double) -> String {
        let formatted = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        guard formatted.contains(".") else { return formatted }
        var result = formatted
        while result.hasSuffix("0") { result.removeLast() }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }
}
