import Foundation
import AVFoundation

/// New-mail sounds. All are original synthesised tones made for this app.
/// Rule (legal): no third-party recordings, and no third-party product,
/// company or catch-phrase names in labels, file names or spoken text.
/// The spoken option uses the device voice with our own wording.
enum MailSound: String, CaseIterable, Identifiable {
    case none, twoToneDrop, mailboxTriad, terminalBeep, spoken
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "None (silent)"
        case .twoToneDrop: return "Two-tone drop"
        case .mailboxTriad: return "Mailbox chime (three notes)"
        case .terminalBeep: return "Terminal beep"
        case .spoken: return "Spoken “New mail.” (device voice)"
        }
    }
    var resourceName: String? {
        switch self {
        case .twoToneDrop: return "two-tone-drop"
        case .mailboxTriad: return "mailbox-triad"
        case .terminalBeep: return "terminal-beep"
        default: return nil
        }
    }
}

enum MailSoundStore {
    private static let key = "mailSound.v1"
    static var selected: MailSound {
        get { MailSound(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .twoToneDrop }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

final class MailSoundPlayer: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = MailSoundPlayer()
    /// Our own wording — never a third party.s slogan.
    static let spokenText = "New mail."
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()
    func play(_ sound: MailSound = MailSoundStore.selected) {
        switch sound {
        case .none: return
        case .spoken:
            let u = AVSpeechUtterance(string: Self.spokenText)
            u.rate = 0.48
            synth.speak(u)
        default:
            guard let name = sound.resourceName,
                  let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
            player = try? AVAudioPlayer(contentsOf: url)
            player?.play()
        }
    }
}
