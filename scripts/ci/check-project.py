"""Prints project.yml cut down to the printer module, the Live Activity and an empty app that holds them."""
import json, os, re, subprocess, sys

# No YAML library on the runner's Python: Ruby has one.
project = json.loads(subprocess.check_output(["ruby", "-ryaml", "-rjson", "-e", "puts JSON.dump(YAML.load_file('project.yml'))"]))
project["name"] = "Check"
project["packages"] = {k: v for k, v in project["packages"].items() if k in ("CocoaMQTT", "ZIPFoundation")}
targets = project["targets"]
os.makedirs("build/check-app", exist_ok=True)
open("build/check-app/App.swift", "w").write(
    "import BambuPrint\nimport SwiftUI\n@main struct CheckApp: App {\n"
    "    init() { BambuHub.shared.start() }\n"
    "    var body: some Scene { WindowGroup { BambuPrinterTab() } }\n}\n")
app = {
    "type": "application", "platform": "iOS",
    "sources": [{"path": "build/check-app"}, {"path": "widget/PrintControlIntent.swift"}],
    "dependencies": [{"target": "BambuPrint"}, {"target": "PrintLiveWidget"}],
    "settings": {"base": {"PRODUCT_BUNDLE_IDENTIFIER": "com.gillsaab.printdeck", "GENERATE_INFOPLIST_FILE": "YES"}},
}
project["targets"] = {"Check": app, "BambuPrint": targets["BambuPrint"], "PrintLiveWidget": targets["PrintLiveWidget"]}
print(json.dumps(project, indent=1))
