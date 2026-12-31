from pathlib import Path
p=Path('clients/apple/App/Planner.swift')
s=p.read_text()
start="    private var plan: some View {\\n        planLayers\\n".replace("\\n","\n")
entry="                MobileAgenda(store: store)\n                    .task { await PreviewUpdates.check() }"
assert s.count(start)==1 and s.count(entry)==1
s=s.replace(start,start+"        #if os(iOS)\n"+Path("rows.swift.txt").read_text()+"\n        #endif\n")
s=s.replace(entry,"                let narrow = ProcessInfo.processInfo.environment[\"NARROW\"] == \"1\"\n                MobileAgenda(store: store)\n                    .frame(width: narrow ? 320 : nil, height: narrow ? 568 : nil)\n                    .task { await PreviewUpdates.check() }")
p.write_text(s)
if "store.fixturePrompt()" in s:
    store=Path("clients/apple/App/Store.swift")
    store.write_text(store.read_text().replace("    @MainActor func displayFixtureSession(", '    @MainActor func fixturePrompt() { plan.breakPrompt = "choices" }\n    @MainActor func displayFixtureSession('))
