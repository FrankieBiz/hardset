import Foundation

/// What to do with an alarm ID the journal has retired, given whether the OS lets Hardset manage
/// its alarms and what the OS said when asked whether the alarm still exists.
///
/// The OS does not behave the same way when permission is off. Some builds report a denied app's
/// alarms as absent, so an absence proves nothing while denied; others refuse the query outright.
/// Either way the ID must stay in the journal until permission returns and the OS can answer, or
/// an alarm that is still scheduled rings with no record of it. Once permission is granted an
/// absent alarm is finished, and a present one is canceled.
public enum RetiredAlarmDisposition: Equatable, Sendable {
  /// Nothing to cancel: forget the ID.
  case drop
  /// Cancel the alarm, then forget the ID. A cancellation failure is visible while permission is
  /// granted, and keeps the ID while it is not.
  case cancel
  /// Keep the ID for a later pass, without calling the OS to cancel it.
  case keep
}

public enum RestAlarmLedger {
  /// `found` is `nil` when the OS could not say whether the alarm exists.
  public static func disposition(authorized: Bool, found: Bool?) -> RetiredAlarmDisposition {
    if authorized {
      // An absent alarm is already gone. A present one, or one the OS would not describe, is
      // canceled, and a failure to do so is reported rather than forgotten.
      return found == false ? .drop : .cancel
    }
    // Denied: only an alarm the OS shows us can be canceled, and a failed attempt keeps the ID.
    return found == true ? .cancel : .keep
  }
}
