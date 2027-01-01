import SwiftUI
import DrRobotCore

/// The "Something's wrong" screen: say what you saw, run one read-only check,
/// get a plain-word answer to "was I hacked?" — and, when the trouble is on
/// the glass, the one-picture comparison that settles software against
/// hardware. The comparison is the user's own eyes, on purpose: nobody knows
/// better what the screen should look like, and nothing is sent anywhere.
struct TriageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page("Something's wrong") {
            Card(title: "What did you notice?") {
                Picker("What did you notice?", selection: $model.triageSymptom) {
                    ForEach(Triage.Symptom.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                HStack(spacing: 12) {
                    Button {
                        Task { await model.runTriage() }
                    } label: {
                        Label("Run the check", systemImage: "stethoscope")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.ready)

                    if model.currentDevice == nil {
                        Text("No phone is connected.").font(.callout).foregroundStyle(.secondary)
                    } else if !model.ready {
                        Text("Accept the USB-debugging prompt on the phone first.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }

                Text("Read-only, about half a minute. The answer comes with the evidence behind it — and an honest limit, not a false all-clear.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let v = model.triage {
                verdictCard(v)
                if model.triageSymptom == .displayBroken { compareCard }
                nextCard(v)
            } else if !model.busy {
                Card {
                    Text("Run the check to get an answer in plain words — with the evidence that produced it.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: the verdict

    func verdictCard(_ v: Triage.Verdict) -> some View {
        Card {
            Text(v.headline)
                .font(.title3.bold())
                .foregroundStyle(v.indicatorsFound ? Color.red : Color.green)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(v.evidence, id: \.self) { e in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: v.indicatorsFound ? "exclamationmark.triangle.fill" : "checkmark.circle")
                        .foregroundStyle(v.indicatorsFound ? Color.orange : Color.green)
                        .font(.callout)
                        .accessibilityHidden(true)
                    Text(e).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }

            if !v.recentChanges.isEmpty {
                Text("What changed in the last 3 days")
                    .font(.headline).padding(.top, 4)
                ForEach(v.recentChanges) { ch in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: ch.isSideloaded ? "exclamationmark.arrow.triangle.2.circlepath" : "clock.arrow.circlepath")
                            .foregroundStyle(ch.isSideloaded ? Color.orange : Color.secondary)
                            .font(.callout)
                            .accessibilityHidden(true)
                        Text("\(ch.label) [\(ch.packageID)] — \(ch.kind) \(ch.whenText), "
                             + (ch.isSideloaded ? "outside the Play Store" : "Play Store or Galaxy Store"))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: one picture: software or hardware

    var compareCard: some View {
        Card(title: "One picture settles it: software or hardware") {
            if let answer = model.triageDifferential {
                Label {
                    Text(answer.interpretation).font(.callout).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: answer == .fineInCapture ? "wrench.and.screwdriver" : "shippingbox")
                        .foregroundStyle(answer == .fineInCapture ? Color.orange : Color.secondary)
                }
                Text("Run the check again to compare another picture.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !model.shotsAllowed {
                Label("Dr Robot is not allowed to take screenshots yet.", systemImage: "lock")
                    .font(.headline)
                HStack {
                    Button("Allow screenshots…") { model.showScreenshotsConsent = true }
                    Text("Its own permission, separate from reading the phone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 12) {
                    Button {
                        Task { await model.captureForTriage() }
                    } label: {
                        Label("Take the picture now", systemImage: "camera")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.ready)
                }
                Text("Make the phone show the problem — shade pulled down, whatever is broken — then take one picture. One deliberate press; Dr Robot never captures in the background.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let path = model.triageShotPath, let img = NSImage(contentsOfFile: path) {
                    Image(nsImage: img)
                        .resizable().aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 320)
                        .cornerRadius(6)
                        .accessibilityLabel("The saved screenshot")
                    Text("Now compare: does the saved picture show the problem too?")
                        .font(.callout.weight(.semibold))
                    HStack {
                        Button("Yes — broken in the picture too") { model.recordDifferential(.brokenInCapture) }
                        Button("No — the picture looks fine") { model.recordDifferential(.fineInCapture) }
                        Button("The picture is black") { model.recordDifferential(.blackCapture) }
                    }
                }
            }
        }
    }

    // MARK: what to do next

    func nextCard(_ v: Triage.Verdict) -> some View {
        Card(title: "What to do next") {
            ForEach(Array(v.nextSteps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if v.indicatorsFound {
                Button("Open Fix issues") { model.goToFixes() }
                    .padding(.top, 2)
            }
            Text(v.caveat)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }
}
