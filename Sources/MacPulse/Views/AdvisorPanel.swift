import SwiftUI

struct AdvisorPanel: View {
    @Bindable var advisor: AIAdvisorService
    @State private var confirming: ProcessRecord.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Boost Advisor", systemImage: "sparkles").font(.headline)
                Spacer()
                if advisor.busy { ProgressView().controlSize(.small) }
                Button(advisor.status == nil ? "Run check" : "Check again") {
                    Task { await advisor.analyze() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(advisor.goal.isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AdvisorScenario.allCases, id: \.self) { scenario in
                        Button(scenario.rawValue) { advisor.scenario = scenario }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(advisor.scenario == scenario ? .accentColor : .secondary)
                            .accessibilityAddTraits(advisor.scenario == scenario ? .isSelected : [])
                    }
                }
            }
            if advisor.scenario == .custom {
                TextField("Describe your goal, e.g. save memory while using Xcode", text: $advisor.custom)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await advisor.analyze() } }
            }
            Text(advisor.scenario.guidance)
                .foregroundStyle(.secondary)
            if let status = advisor.status {
                Text(status).font(.callout.weight(.medium))
            }
            ForEach(advisor.recommendations) { row in
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).fontWeight(.medium).lineLimit(1)
                        Text("CPU \(row.cpuLabel) · RAM \(row.ramLabel)")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !advisor.sample {
                        Button("Keep") { advisor.keep(row.id) }
                            .help("Add to the Gaming Mode allowlist")
                        Button("Quit…") { confirming = row.id }
                            .confirmationDialog("Ask \(row.name) to quit?", isPresented: Binding(
                                get: { confirming == row.id },
                                set: { if !$0 { confirming = nil } }
                            ), titleVisibility: .visible) {
                                Button("Quit App", role: .destructive) {
                                    Task { await advisor.quit(row.id) }
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Save your work first. MacPulse will only request a normal quit.")
                            }
                    }
                }
            }
        }
        .disabled(advisor.busy)
    }
}

struct AdvisorSettings: View {
    @Bindable var advisor: AIAdvisorService

    var body: some View {
        Section {
            Toggle("Use OpenAI-compatible Structured Outputs", isOn: $advisor.config.enabled)
            if advisor.config.enabled {
                TextField("Chat completions URL", text: $advisor.config.endpoint)
                    .onChange(of: advisor.config.endpoint) { advisor.config.key = "" }
                TextField("Model", text: $advisor.config.model)
                SecureField("API key", text: $advisor.config.key)
                if advisor.config.url == nil {
                    Text("Enter a full HTTPS endpoint or a local loopback HTTP URL.")
                }
                Text(advisor.config.ready ? "Remote ranking enabled for live checks." : "Offline until configuration is complete.")
            }
        } header: {
            Text("Boost Advisor")
        } footer: {
            Text("Checks run offline by default and if a request fails. Remote checks send your goal and eligible app names, CPU and RAM readings to the configured provider. Settings and key stay in memory for this session. Changing the endpoint clears the key.")
        }
    }
}
