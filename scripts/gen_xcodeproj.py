#!/usr/bin/env python3
"""產生 TWStockRadar.xcodeproj（不依賴 xcodegen，只用標準函式庫）。

用法：python3 scripts/gen_xcodeproj.py
新增或刪除 .swift 檔後重新執行即可。
"""
import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJ = "TWStockRadar"
BUNDLE = "tw.stockradar.mac"
DEPLOY = "13.0"

TARGETS = [
    # (名稱, 資料夾, 類型)
    ("TWStockRadar", "TWStockRadar", "app"),
    ("TWStockRadarTests", "TWStockRadarTests", "unit"),
    ("TWStockRadarUITests", "TWStockRadarUITests", "ui"),
]


def uid(*parts: str) -> str:
    """以內容產生固定的 24 碼 ID，重複執行結果相同。"""
    return hashlib.md5("|".join(parts).encode()).hexdigest()[:24].upper()


def q(s: str) -> str:
    return '"' + s.replace('"', '\\"') + '"'


def swift_files(folder: str) -> list[str]:
    out = []
    for dirpath, _, files in os.walk(os.path.join(ROOT, folder)):
        for f in sorted(files):
            if f.endswith(".swift"):
                out.append(os.path.relpath(os.path.join(dirpath, f), os.path.join(ROOT, folder)))
    return sorted(out)


def main() -> None:
    objs: dict[str, str] = {}
    root_group = uid("group", "root")
    products_group = uid("group", "products")
    project_id = uid("project")
    target_ids = {t[0]: uid("target", t[0]) for t in TARGETS}
    product_ids = {t[0]: uid("product", t[0]) for t in TARGETS}
    group_children = []

    for name, folder, kind in TARGETS:
        files = swift_files(folder)
        if not files:
            print(f"警告：{folder} 沒有 swift 檔", file=sys.stderr)
        gid = uid("group", folder)
        group_children.append(gid)
        # 依子資料夾建立群組
        sub_groups: dict[str, list[str]] = {}
        build_files = []
        for f in files:
            fref = uid("file", folder, f)
            bfile = uid("build", folder, f)
            objs[fref] = (f"{{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; "
                          f"path = {q(os.path.basename(f))}; sourceTree = \"<group>\"; }}")
            objs[bfile] = f"{{isa = PBXBuildFile; fileRef = {fref}; }}"
            build_files.append(bfile)
            sub = os.path.dirname(f)
            sub_groups.setdefault(sub, []).append(fref)
        children = list(sub_groups.get("", []))
        for sub in sorted(k for k in sub_groups if k):
            sgid = uid("group", folder, sub)
            objs[sgid] = (f"{{isa = PBXGroup; children = ({', '.join(sub_groups[sub])}, ); "
                          f"path = {q(sub)}; sourceTree = \"<group>\"; }}")
            children.append(sgid)
        objs[gid] = (f"{{isa = PBXGroup; children = ({', '.join(children)}, ); "
                     f"path = {q(folder)}; sourceTree = \"<group>\"; }}")

        sources = uid("sources", name)
        frameworks = uid("frameworks", name)
        objs[sources] = (f"{{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; "
                         f"files = ({', '.join(build_files)}, ); runOnlyForDeploymentPostprocessing = 0; }}")
        objs[frameworks] = ("{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ( ); "
                            "runOnlyForDeploymentPostprocessing = 0; }")

        ext = "app" if kind == "app" else "xctest"
        ptype = {"app": "com.apple.product-type.application",
                 "unit": "com.apple.product-type.bundle.unit-test",
                 "ui": "com.apple.product-type.bundle.ui-testing"}[kind]
        ftype = "wrapper.application" if kind == "app" else "wrapper.cfbundle"
        objs[product_ids[name]] = (f"{{isa = PBXFileReference; explicitFileType = {ftype}; includeInIndex = 0; "
                                   f"path = {q(name + '.' + ext)}; sourceTree = BUILT_PRODUCTS_DIR; }}")

        common = {
            "CODE_SIGN_STYLE": "Automatic",
            "CODE_SIGN_IDENTITY": "\"-\"",
            "DEVELOPMENT_TEAM": "\"\"",
            "MACOSX_DEPLOYMENT_TARGET": DEPLOY,
            "SWIFT_VERSION": "5.0",
            "GENERATE_INFOPLIST_FILE": "YES",
            "CURRENT_PROJECT_VERSION": "1",
            "MARKETING_VERSION": "1.0",
            "SDKROOT": "macosx",
        }
        if kind == "app":
            common.update({
                "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE,
                "PRODUCT_NAME": "\"$(TARGET_NAME)\"",
                "INFOPLIST_KEY_CFBundleDisplayName": q("台股 AI 雷達"),
                "INFOPLIST_KEY_LSApplicationCategoryType": q("public.app-category.finance"),
                "INFOPLIST_KEY_NSHumanReadableCopyright": q("僅整理公開資訊，不構成投資建議"),
                "ENABLE_HARDENED_RUNTIME": "NO",
                "ENABLE_APP_SANDBOX": "NO",
                "ENABLE_TESTABILITY": "YES",
                "LD_RUNPATH_SEARCH_PATHS": "\"@executable_path/../Frameworks\"",
                "COMBINE_HIDPI_IMAGES": "YES",
            })
        elif kind == "unit":
            common.update({
                "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".tests",
                "PRODUCT_NAME": "\"$(TARGET_NAME)\"",
                "BUNDLE_LOADER": "\"$(TEST_HOST)\"",
                "TEST_HOST": "\"$(BUILT_PRODUCTS_DIR)/TWStockRadar.app/Contents/MacOS/TWStockRadar\"",
            })
        else:
            common.update({
                "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + ".uitests",
                "PRODUCT_NAME": "\"$(TARGET_NAME)\"",
                "TEST_TARGET_NAME": "TWStockRadar",
            })
        cfg_ids = []
        for cfg in ("Debug", "Release"):
            cid = uid("cfg", name, cfg)
            settings = dict(common)
            if cfg == "Debug":
                settings["SWIFT_OPTIMIZATION_LEVEL"] = "\"-Onone\""
                settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            body = " ".join(f"{k} = {v};" for k, v in settings.items())
            objs[cid] = f"{{isa = XCBuildConfiguration; buildSettings = {{ {body} }}; name = {cfg}; }}"
            cfg_ids.append(cid)
        clist = uid("cfglist", name)
        objs[clist] = (f"{{isa = XCConfigurationList; buildConfigurations = ({', '.join(cfg_ids)}, ); "
                       f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }}")

        deps = ""
        if kind != "app":
            proxy = uid("proxy", name)
            dep = uid("dep", name)
            objs[proxy] = (f"{{isa = PBXContainerItemProxy; containerPortal = {project_id}; proxyType = 1; "
                           f"remoteGlobalIDString = {target_ids['TWStockRadar']}; remoteInfo = TWStockRadar; }}")
            objs[dep] = f"{{isa = PBXTargetDependency; target = {target_ids['TWStockRadar']}; targetProxy = {proxy}; }}"
            deps = dep
        objs[target_ids[name]] = (
            f"{{isa = PBXNativeTarget; buildConfigurationList = {clist}; buildPhases = ({sources}, {frameworks}, ); "
            f"buildRules = ( ); dependencies = ({deps}); name = {name}; productName = {name}; "
            f"productReference = {product_ids[name]}; productType = {q(ptype)}; }}")

    objs[products_group] = (f"{{isa = PBXGroup; children = ({', '.join(product_ids.values())}, ); "
                            f"name = Products; sourceTree = \"<group>\"; }}")
    objs[root_group] = (f"{{isa = PBXGroup; children = ({', '.join(group_children)}, {products_group}, ); "
                        f"sourceTree = \"<group>\"; }}")

    proj_cfgs = []
    for cfg in ("Debug", "Release"):
        cid = uid("projcfg", cfg)
        extra = ("DEBUG_INFORMATION_FORMAT = dwarf; ONLY_ACTIVE_ARCH = YES; ENABLE_TESTABILITY = YES; "
                 "GCC_OPTIMIZATION_LEVEL = 0;" if cfg == "Debug" else
                 "DEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\"; SWIFT_COMPILATION_MODE = wholemodule;")
        objs[cid] = (f"{{isa = XCBuildConfiguration; buildSettings = {{ ALWAYS_SEARCH_USER_PATHS = NO; "
                     f"CLANG_ENABLE_MODULES = YES; MACOSX_DEPLOYMENT_TARGET = {DEPLOY}; SDKROOT = macosx; "
                     f"SWIFT_VERSION = 5.0; {extra} }}; name = {cfg}; }}")
        proj_cfgs.append(cid)
    proj_clist = uid("projcfglist")
    objs[proj_clist] = (f"{{isa = XCConfigurationList; buildConfigurations = ({', '.join(proj_cfgs)}, ); "
                        f"defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }}")
    attrs = " ".join(f"{target_ids[t[0]]} = {{CreatedOnToolsVersion = 15.0; "
                     f"{'TestTargetID = ' + target_ids['TWStockRadar'] + ';' if t[2] != 'app' else ''} }};"
                     for t in TARGETS)
    objs[project_id] = (
        f"{{isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1500; "
        f"LastUpgradeCheck = 1500; TargetAttributes = {{ {attrs} }}; }}; buildConfigurationList = {proj_clist}; "
        f"compatibilityVersion = \"Xcode 14.0\"; developmentRegion = \"zh-Hant\"; hasScannedForEncodings = 0; "
        f"knownRegions = (en, Base, \"zh-Hant\", ); mainGroup = {root_group}; productRefGroup = {products_group}; "
        f"projectDirPath = \"\"; projectRoot = \"\"; targets = ({', '.join(target_ids.values())}, ); }}")

    lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 56;",
             "\tobjects = {"]
    for k in sorted(objs):
        lines.append(f"\t\t{k} = {objs[k]};")
    lines += ["\t};", f"\trootObject = {project_id};", "}", ""]

    proj_dir = os.path.join(ROOT, f"{PROJ}.xcodeproj")
    os.makedirs(os.path.join(proj_dir, "xcshareddata", "xcschemes"), exist_ok=True)
    with open(os.path.join(proj_dir, "project.pbxproj"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))

    def ref(name: str) -> str:
        ext = "app" if name == "TWStockRadar" else "xctest"
        return (f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{target_ids[name]}" '
                f'BuildableName = "{name}.{ext}" BlueprintName = "{name}" ReferencedContainer = "container:{PROJ}.xcodeproj"/>')

    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1500" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref("TWStockRadar")}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES" codeCoverageEnabled = "YES">
      <Testables>
         <TestableReference skipped = "NO">
            {ref("TWStockRadarTests")}
         </TestableReference>
         <TestableReference skipped = "NO">
            {ref("TWStockRadarUITests")}
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref("TWStockRadar")}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref("TWStockRadar")}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"/>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"/>
</Scheme>
'''
    with open(os.path.join(proj_dir, "xcshareddata", "xcschemes", f"{PROJ}.xcscheme"), "w", encoding="utf-8") as fh:
        fh.write(scheme)
    print(f"已產生 {proj_dir}")


if __name__ == "__main__":
    main()
