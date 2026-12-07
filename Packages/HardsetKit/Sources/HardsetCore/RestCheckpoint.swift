import Foundation

/// A durable desired state plus OS operations still needing reconciliation.
/// Old alarm IDs stay recorded until cancellation succeeds, including across process death.
public struct RestCheckpoint: Codable, Hashable, Sendable {
  /// An alarm ID the journal has retired and is still waiting to clean up after.
  public struct RetiredAlarm: Hashable, Sendable {
    public let id: UUID
    /// Whether the alarm was ever handed to the OS, or might have been: the journal records the
    /// attempt before the request, so a crash between the two still reads as scheduled. `false` only
    /// for an ID that was minted for a rest and never asked for, as every rest is while alarms are
    /// denied, which has nothing for the OS to cancel. Defaults to `true`: an alarm with no record
    /// of the attempt is treated as one the OS may hold.
    public let wasScheduled: Bool

    public init(id: UUID, wasScheduled: Bool = true) {
      self.id = id
      self.wasScheduled = wasScheduled
    }
  }

  public let state: RestTimerState
  public let metadata: RestMetadata?
  public let alarmID: UUID?
  public let scheduledAlarmID: UUID?
  public let retiredAlarms: [RetiredAlarm]
  /// Every retired alarm still being cleaned up, scheduled or not, in the order they were retired.
  public var retiredAlarmIDs: [UUID] { retiredAlarms.map(\.id) }

  /// Every retired alarm is taken to have been scheduled: the safe reading, for a caller that does
  /// not know.
  public init(state: RestTimerState = .idle, metadata: RestMetadata? = nil,
    alarmID: UUID? = nil, scheduledAlarmID: UUID? = nil, retiredAlarmIDs: [UUID] = []) {
    self.init(state: state, metadata: metadata, alarmID: alarmID, scheduledAlarmID: scheduledAlarmID,
      retiredAlarms: retiredAlarmIDs.map { RetiredAlarm(id: $0) })
  }

  public init(state: RestTimerState = .idle, metadata: RestMetadata? = nil,
    alarmID: UUID? = nil, scheduledAlarmID: UUID? = nil, retiredAlarms: [RetiredAlarm]) {
    self.state = state; self.metadata = metadata; self.alarmID = alarmID
    self.scheduledAlarmID = scheduledAlarmID
    self.retiredAlarms = retiredAlarms
  }

  // MARK: - Journal format
  //
  // `retiredAlarmIDs` stays a plain array of IDs on disk, as it has always been, and the alarms that
  // were never scheduled are named once more in `unscheduledRetiredAlarmIDs`. A row written before
  // the flag has no such key and reads as every alarm scheduled; a build that does not know the key
  // reads the same IDs it always did and keeps them all.
  private enum CodingKeys: String, CodingKey {
    case state, metadata, alarmID, scheduledAlarmID, retiredAlarmIDs, unscheduledRetiredAlarmIDs
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let ids = try container.decodeIfPresent([UUID].self, forKey: .retiredAlarmIDs) ?? []
    let unscheduled = Set(
      try container.decodeIfPresent([UUID].self, forKey: .unscheduledRetiredAlarmIDs) ?? [])
    self.init(
      state: try container.decode(RestTimerState.self, forKey: .state),
      metadata: try container.decodeIfPresent(RestMetadata.self, forKey: .metadata),
      alarmID: try container.decodeIfPresent(UUID.self, forKey: .alarmID),
      scheduledAlarmID: try container.decodeIfPresent(UUID.self, forKey: .scheduledAlarmID),
      retiredAlarms: ids.map { RetiredAlarm(id: $0, wasScheduled: !unscheduled.contains($0)) })
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(state, forKey: .state)
    try container.encodeIfPresent(metadata, forKey: .metadata)
    try container.encodeIfPresent(alarmID, forKey: .alarmID)
    try container.encodeIfPresent(scheduledAlarmID, forKey: .scheduledAlarmID)
    try container.encode(retiredAlarmIDs, forKey: .retiredAlarmIDs)
    let unscheduled = retiredAlarms.filter { !$0.wasScheduled }.map(\.id)
    if !unscheduled.isEmpty {
      try container.encode(unscheduled, forKey: .unscheduledRetiredAlarmIDs)
    }
  }
}
