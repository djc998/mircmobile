import Cocoa
import Combine
import FlutterMacOS
import NaturalLanguage
import SwiftUI
import Translation

class MainFlutterWindow: NSWindow {
  private let translate = TranslateChannel()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(
      name: "irc_client/translate",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      self?.translate.handle(call, host: { [weak self] in self }, result: result)
    }

    super.awakeFromNib()
  }
}

/// Translates one message at a time on the device with Apple's Translation
/// framework (docs/features/translate.md). SwiftUI hands out the session,
/// so an invisible view hosts it; iOS asks before downloading a language.
@available(iOS 18.0, macOS 15.0, *)
@MainActor
final class MessageTranslator: ObservableObject {
  struct Job {
    let text: String
    let source: Locale.Language?
    let target: Locale.Language
    let done: (Result<(text: String, source: String), Error>) -> Void
  }

  @Published var configuration: TranslationSession.Configuration?
  private var queue: [Job] = []
  private var running = false

  func translate(_ job: Job) {
    queue.append(job)
    next()
  }

  private func next() {
    guard !running, let job = queue.first else { return }
    running = true
    let wanted = TranslationSession.Configuration(source: job.source, target: job.target)
    if configuration?.source == wanted.source, configuration?.target == wanted.target {
      configuration?.invalidate()
    } else {
      configuration = wanted
    }
  }

  func run(_ session: TranslationSession) async {
    guard running, !queue.isEmpty else { return }
    let job = queue.removeFirst()
    do {
      let r = try await session.translate(job.text)
      job.done(.success((r.targetText, r.sourceLanguage.minimalIdentifier)))
    } catch {
      job.done(.failure(error))
    }
    running = false
    next()
  }

  /// The language of [text], or nil when it's too short to tell (the system
  /// then asks).
  static func detect(_ text: String) -> Locale.Language? {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.5
    else { return nil }
    return Locale.Language(identifier: best.key.rawValue)
  }
}

@available(iOS 18.0, macOS 15.0, *)
struct MessageTranslatorView: View {
  @ObservedObject var translator: MessageTranslator

  var body: some View {
    Color.clear.translationTask(translator.configuration) { session in
      await translator.run(session)
    }
  }
}

/// `irc_client/translate`: `engine` ("apple", or nil before iOS 18 and
/// macOS 15) and `translate` {text, to} -> {text, from}.
final class TranslateChannel {
  private var translator: AnyObject?

  func handle(_ call: FlutterMethodCall, host: () -> NSWindow?, result: @escaping FlutterResult) {
    guard #available(iOS 18.0, macOS 15.0, *) else {
      result(call.method == "engine" ? nil : FlutterMethodNotImplemented)
      return
    }
    switch call.method {
    case "engine":
      result("apple")
    case "translate":
      guard let args = call.arguments as? [String: String], let text = args["text"],
        let to = args["to"]
      else {
        result(FlutterError(code: "bad-args", message: nil, details: nil))
        return
      }
      MainActor.assumeIsolated {
        guard let translator = attach(host()) else {
          result(FlutterError(code: "unavailable", message: nil, details: nil))
          return
        }
        let target = Locale.Language(identifier: to)
        let source = MessageTranslator.detect(text)
        if let source, source.languageCode == target.languageCode {
          result(FlutterError(code: "same-language", message: nil, details: nil))
          return
        }
        translator.translate(
          .init(text: text, source: source, target: target) { outcome in
            switch outcome {
            case .success(let r):
              result(["text": r.text, "from": r.source])
            case .failure(let error):
              result(FlutterError(code: "failed", message: "\(error)", details: nil))
            }
          })
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @available(iOS 18.0, macOS 15.0, *)
  @MainActor
  private func attach(_ host: NSWindow?) -> MessageTranslator? {
    if let translator = translator as? MessageTranslator { return translator }
    guard let host else { return nil }
    let created = MessageTranslator()
    let view = MessageTranslatorView(translator: created)
    guard let content = host.contentView else { return nil }
    let hosted = NSHostingView(rootView: view)
    hosted.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
    hosted.setAccessibilityHidden(true)
    content.addSubview(hosted)
    translator = created
    return created
  }
}
