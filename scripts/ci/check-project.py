"""Prints project.yml cut down to the printer module, the Live Activity and an empty app that holds them."""
import json, subprocess

# No YAML library on the runner's Python: Ruby has one.
project = json.loads(subprocess.check_output(["ruby", "-ryaml", "-rjson", "-e", "puts JSON.dump(YAML.load_file('project.yml'))"]))
project["name"] = "Check"
project["packages"] = {k: v for k, v in project["packages"].items() if k in ("CocoaMQTT", "ZIPFoundation")}
targets = project["targets"]
# The Home Screen widget too, for a picture of it.
targets["BambuPrint"]["sources"].append({"path": "widget/PrintHomeWidget.swift"})
app = {
    "type": "application", "platform": "iOS",
    "sources": [{"path": "scripts/ci/check-app.swift"}, {"path": "widget/PrintControlIntent.swift"}],
    "dependencies": [{"target": "BambuPrint"}, {"target": "PrintLiveWidget"}],
    "postCompileScripts": [{"name": "Resources", "basedOnDependencyAnalysis": False, "script":
        'bambu="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Bambu"; mkdir -p "$bambu"; cp -R "$SRCROOT/bambu/Resources/." "$bambu/"; cp -R "$SRCROOT/tests/prints" "$bambu/../"'}],
    "settings": {"base": {"PRODUCT_BUNDLE_IDENTIFIER": "com.gillsaab.printdeck", "GENERATE_INFOPLIST_FILE": "YES",
                          "INFOPLIST_KEY_NSSupportsLiveActivities": "YES", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES"}},
}
project["targets"] = {"Check": app, "BambuPrint": targets["BambuPrint"], "PrintLiveWidget": targets["PrintLiveWidget"]}
print(json.dumps(project, indent=1))
