import Foundation

/// What the model reads when the person taps "Denegar". It says where the "no" came from:
/// models used to answer that the computer had a prompt open waiting for a yes.
public enum PermissionDenial {
    /// The timeline looks for this to show "No lo permitiste" instead of a failure.
    static let marker = "La persona tocó Denegar"
    static let message = marker + " en su iPhone y no se hizo nada. No lo repitas ni busques otra forma de lograrlo: pregúntale qué prefiere."
}
