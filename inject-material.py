from pathlib import Path
p=Path('clients/apple/App/ScrollStage.swift')
s=p.read_text()
start='    struct MacBarMaterial: View {'
assert '.contrast(1.36)' in s
p.write_text(s.replace(start,start+'''
        @AppStorage("ProbeAmount") private var amount: Double = 1.36
''').replace('.contrast(1.36)','.contrast(amount)'))
p=Path('clients/apple/Tests/FocusRestart.swift')
s=p.read_text()
body='''
            for amount in [1.0, 1.10, 1.18, 1.22, 1.26, 1.28, 1.30, 1.32, 1.34, 1.36] {
                UserDefaults.standard.set(amount, forKey: "ProbeAmount")
                let index = String(Int((amount * 100).rounded()))
                for (appearance, tag) in [(NSAppearance.Name.aqua,"light"), (.darkAqua,"dark")] {
                    await capturePlan("probe-STAGE-" + index + "-" + tag, appearance, settle: 240)
                }
            }
            UserDefaults.standard.set(1.36, forKey: "ProbeAmount")
            try? await Task.sleep(for: .milliseconds(350))
'''
for stage,marker in [('idle','await capturePlan("idle-long-light", .aqua)'),('half','await capturePlan("idle-half-green-return-light", .aqua'),('shifted','await capturePlan("idle-under-header-return-dark", .darkAqua')]:
    assert s.count(marker)==1
    i=s.index('\n',s.index(marker))
    s=s[:i]+body.replace('STAGE',stage)+s[i:]
p.write_text(s)
