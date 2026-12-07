import Foundation

/// How a machine's labelled load is produced, as the `machines.loadType` column stores it.
///
/// The raw values are permanent strings: the column is synchronized and its set of values is
/// append-only, like the muscle tokens, so a case may be added and none renamed. They are used
/// for wording only. No arithmetic reads a load type, because nothing in the app knows the ratio from
/// the number on a machine to the force at its handle: a pulley, cam or lever can make a labelled
/// kilogram heavier or lighter there, and no study measures it for commercial equipment. What the
/// app does know is what the lifter typed, so each sentence here says what that number is.
///
/// Every machine written today is `unknown` (`GymStore` stores that string), so the `unknown` wording
/// is the one lifters read, and it is complete on its own: it says what the number is without
/// needing to know the kind of machine.
public enum MachineLoadType: String, Hashable, Sendable, CaseIterable {
  /// A pin or selector stack, where the number is the label on the stack.
  case selectorized
  /// A cable stack, where the number is the label on the stack and the pulleys sit between it and
  /// the handle.
  case cable
  /// A machine the lifter loads with plates, where the number is the plates added and not the sled,
  /// arm or lever that carries them.
  case plateLoaded
  /// A Smith bar, where the number is the plates added to the bar.
  case smith
  /// Not recorded. The column's default, and what any string this build does not know reads as.
  case unknown

  /// Reads the stored string. A value this build does not know is `unknown`, never a crash and
  /// never a guess: the column is synchronized, so another device may have written a newer one.
  public init(storedValue: String) {
    self = MachineLoadType(rawValue: storedValue) ?? .unknown
  }

  /// What the logged number is, completing "each load is taken ...".
  public var loadBasis: String {
    switch self {
    case .unknown: "as labelled on the machine"
    case .selectorized, .cable: "as labelled on the machine's weight stack"
    case .plateLoaded, .smith: "as the plates you added"
    }
  }

  /// A machine's estimated max, in words: which scale the figure is on and what its load is.
  public var estimateScaleSentence: String {
    "On this machine's scale: each load is taken \(loadBasis), not measured at the handle."
  }

  /// Why the number is a label and not the load at the handle.
  public var handleCaveat: String {
    switch self {
    case .unknown, .selectorized, .cable:
      "A pulley or lever can make a labelled kilogram heavier or lighter at the handle."
    case .plateLoaded, .smith:
      "A sled, lever or rail can make the plates you added heavier or lighter at the handle."
    }
  }

  /// The loads of a whole workout, where each set was on a machine of one type or another. One type
  /// throughout is worded as that type; a mix is worded as `unknown`, which is true of all of them.
  public static func common(of types: Set<MachineLoadType>) -> MachineLoadType {
    if types.count == 1, let only = types.first { return only }
    return .unknown
  }

  /// A workout's volume, in words: what the sum adds up. With no machine in the workout nothing is
  /// labelled, so it says only what it is.
  public static func volumeCaption(for types: Set<MachineLoadType>) -> String {
    guard !types.isEmpty else { return "Sum of weight × reps." }
    return "Sum of weight × reps, \(common(of: types).volumeBasis)."
  }

  /// Completes "Sum of weight × reps, ...".
  var volumeBasis: String {
    switch self {
    case .unknown: "as labelled on each machine"
    case .selectorized, .cable: "as labelled on each machine's weight stack"
    case .plateLoaded, .smith: "as the plates you added to each machine"
    }
  }
}
