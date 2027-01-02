import SwiftUI
import DrRobotCore

/// The "Something's wrong" Doctor Care screen: calm emergency first-aid guidance,
/// symptom-focused read-only check, animated stethoscope scan, plain-word verdict,
/// display software-vs-hardware comparison, and guided on-phone safety steps.
struct TriageView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page("Something's wrong") {
            if model.triageSymptom.isUrgentAttackVector {
                firstAidCard
            }

            Card(title: "What did you notice?", bookmarkAccent: Theme.coralAccent) {
                Picker("What did you notice?", selection: $model.triageSymptom) {
                    ForEach(Triage.Symptom.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Theme.tealHealthy)
                        .font(.callout)
                    Text(model.triageSymptom.whatItChecks)
                        .font(.callout)
                        .foregroundStyle(Theme.paperInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.paperWell.opacity(0.65)))

                HStack(spacing: 12) {
                    Button {
                        Task { await model.runTriage() }
                    } label: {
                        Label("Run Doctor Care scan", systemImage: "stethoscope")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.busy || !model.ready)

                    if model.currentDevice == nil {
                        Text("No phone is connected.")
                            .font(.callout)
                            .foregroundStyle(Theme.paperSecondaryInk)
                    } else if !model.ready {
                        Text("Accept the USB-debugging prompt on the phone first.")
                            .font(.callout)
                            .foregroundStyle(Theme.paperSecondaryInk)
                    }
                }

                Text("Read-only, about half a minute. Nothing is installed on the phone and nothing is uploaded.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.busy {
                ScanningDoctorCard(progress: model.progress, title: "Dr Robot is checking the phone…")
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if let v = model.triage {
                verdictCard(v)
                if model.triageSymptom == .displayBroken { compareCard }
                nextCard(v)
                manualSafetyCard(v.symptom)
            } else if !model.busy {
                Card {
                    Text("Run the Doctor Care scan to get a plain-word answer — with the evidence behind it and what to do next.")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Calm 15-Second First Aid

    var firstAidCard: some View {
        let steps = Triage.emergencyFirstAid(for: model.triageSymptom)
        return Card(title: "First aid — stop the bleeding", bookmarkAccent: Theme.coralAccent) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.coralAccent))
                        Text(step)
                            .font(.body)
                            .foregroundStyle(Theme.paperInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - The Verdict

    func verdictCard(_ v: Triage.Verdict) -> some View {
        Card(bookmarkAccent: v.indicatorsFound ? Theme.coralAccent : Theme.tealHealthy) {
            Text(v.headline)
                .font(.title2.weight(.bold))
                .foregroundStyle(v.indicatorsFound ? Theme.coralAccent : Theme.tealHealthy)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(v.evidence, id: \.self) { e in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: v.indicatorsFound ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(v.indicatorsFound ? Theme.amberWarning : Theme.tealHealthy)
                        .font(.body)
                        .accessibilityHidden(true)
                    Text(e)
                        .font(.body)
                        .foregroundStyle(Theme.paperInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !v.recentChanges.isEmpty {
                Text("What changed in the last 3 days")
                    .font(.headline)
                    .padding(.top, 6)
                ForEach(v.recentChanges) { ch in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: ch.isSideloaded ? "exclamationmark.arrow.triangle.2.circlepath" : "clock.arrow.circlepath")
                            .foregroundStyle(ch.isSideloaded ? Theme.amberWarning : Theme.paperSecondaryInk)
                            .font(.callout)
                            .accessibilityHidden(true)
                        Text("\(ch.label) [\(ch.packageID)] — \(ch.kind) \(ch.whenText), "
                             + (ch.isSideloaded ? "outside the Play Store" : "Play Store or Galaxy Store"))
                            .font(.callout)
                            .foregroundStyle(Theme.paperInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: - One Picture: Software or Hardware

    var compareCard: some View {
        Card(title: "One picture settles it: software or hardware") {
            if let answer = model.triageDifferential {
                Label {
                    Text(answer.interpretation)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: answer == .fineInCapture ? "wrench.and.screwdriver" : "shippingbox")
                        .foregroundStyle(answer == .fineInCapture ? Theme.amberWarning : Theme.paperSecondaryInk)
                }
                Text("Run the check again to compare another picture.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
            } else if !model.shotsAllowed {
                Label("Dr Robot is not allowed to take screenshots yet.", systemImage: "lock")
                    .font(.headline)
                HStack {
                    Button("Allow screenshots…") { model.showScreenshotsConsent = true }
                    Text("Its own permission, separate from reading the phone.")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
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
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                if let path = model.triageShotPath, let img = NSImage(contentsOfFile: path) {
                    Image(nsImage: img)
                        .resizable().aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 320)
                        .cornerRadius(8)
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

    // MARK: - What To Do Next & On-Phone Safety Steps

    func nextCard(_ v: Triage.Verdict) -> some View {
        Card(title: "What to do next") {
            ForEach(Array(v.nextSteps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)")
                    .font(.body)
                    .foregroundStyle(Theme.paperInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                if v.indicatorsFound {
                    Button("Contain & Fix issues") { model.goToFixes() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                Button("Open Incident Report") { model.section = .report }
                    .buttonStyle(.bordered)
            }
            .padding(.top, 4)
            Text(v.caveat)
                .font(.callout)
                .foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    func manualSafetyCard(_ symptom: Triage.Symptom) -> some View {
        let steps = Triage.manualSafetySteps(for: symptom)
        return Card(title: "On-phone safety steps (what USB cannot touch)", bookmarkAccent: Theme.tealHealthy) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1). \(step)")
                    .font(.body)
                    .foregroundStyle(Theme.paperInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
