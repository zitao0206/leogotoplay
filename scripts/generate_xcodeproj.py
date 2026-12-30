#!/usr/bin/env python3
"""
生成 LeoCool 双端、LeoMemo macOS 的 Xcode 工程，以及各产品的独立 workspace 和总 workspace。

不依赖 XcodeGen：按目录扫描源码，生成稳定的 project.pbxproj、共享 scheme 与 workspace。
结构约定（与本仓库目录保持一致）：

    apps/LeoCool/leocool-ios/LeoCool-iOS.xcodeproj      ← 源码 apps/LeoCool/leocool-ios/Sources
    apps/LeoCool/leocool-macos/LeoCool-MacOS.xcodeproj  ← 源码 apps/LeoCool/leocool-macos/Sources
    apps/LeoDrop/leodrop-ios/LeoDrop-iOS.xcodeproj      ← 源码 apps/LeoDrop/leodrop-ios/Sources
    apps/LeoDrop/leodrop-macos/LeoDrop-MacOS.xcodeproj  ← 源码 apps/LeoDrop/leodrop-macos/Sources（Xcode 手工维护）
    apps/LeoMemo/leomemo-macos/LeoMemo-MacOS.xcodeproj  ← 源码 apps/LeoMemo/leomemo-macos/Sources
    packages/LeogotoMemoKit                ← 记忆调度、资料库和学习助手
    packages/LeoAgent                      ← 模型调用
    packages/LeogotoCoolKit                ← LeoCool 共享包
    packages/LeoCommon                     ← LeoCore 基础能力、LeoUI 通用界面
    packages/LeogotoDropKit                ← LeoDrop 业务包
    apps/LeoCool/LeoCool.xcworkspace       ← 只开发 LeoCool
    apps/LeoDrop/LeoDrop.xcworkspace       ← 只开发 LeoDrop
    apps/LeoMemo/LeoMemo.xcworkspace       ← 只开发 LeoMemo
    apps/LeogotoPlay.xcworkspace           ← 同时查看所有产品

LeoCool 新增 / 删除 Swift 文件后执行 `python3 scripts/generate_xcodeproj.py`。
只更新 workspace 时加 --workspaces-only，不改动任何 .xcodeproj。
"""
import argparse
import hashlib
import os


def development_team():
    """真机签名用的 Team ID。

    优先读环境变量 LEOGOTO_DEVELOPMENT_TEAM；否则读 scripts/devteam.local（本机私有，不进仓库）。
    两者都没有就留空——只跑模拟器不需要 Team，真机才需要。
    """
    team = os.environ.get("LEOGOTO_DEVELOPMENT_TEAM", "").strip()
    if team:
        return team
    local_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), "devteam.local")
    if os.path.exists(local_file):
        with open(local_file, encoding="utf-8") as fh:
            team = fh.read().strip()
        if team:
            return team
    return ""


# 对外版本号：iOS / macOS 保持一致。
MARKETING_VERSION = "1.4"


def _build_number_file():
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "build.number")


def current_build_number():
    """共享构建号：iOS / macOS 读同一个文件，保证两端 build 一致。

    递增执行 `python3 scripts/bump_build.py`（或 scripts/bump_build.sh），
    它会把 build.number +1 并重新生成工程。
    """
    try:
        with open(_build_number_file(), encoding="utf-8") as fh:
            return fh.read().strip() or "1"
    except OSError:
        return "1"

REPO_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKSPACE_NAME = "LeogotoPlay"
# 路径相对于 apps/<产品名>/，两个层级的 workspace 共用同一份项目清单。
PRODUCT_PROJECTS = {
    "LeoCool": ("leocool-ios/LeoCool-iOS.xcodeproj", "leocool-macos/LeoCool-MacOS.xcodeproj"),
    "LeoSignal": ("leosignal-macos/LeoSignal.xcodeproj",),
    "LeoMemo": ("leomemo-macos/LeoMemo-MacOS.xcodeproj",),
    "LeoDrop": ("leodrop-ios/LeoDrop-iOS.xcodeproj", "leodrop-macos/LeoDrop-MacOS.xcodeproj"),
}
# packages 下的目录名和 App 直接链接的 library product。业务 Kit 自行依赖 LeoCore。
COOL_PACKAGE_PRODUCTS = (
    ("LeogotoCoolKit", "LeogotoCoolKit"),
    ("LeoCommon", "LeoUI"),
)


def uid(kind, key):
    return hashlib.md5(f"{kind}:{key}".encode("utf-8")).hexdigest()[:24].upper()


def q(value):
    """旧式 plist 字符串：必要时加引号。"""
    allowed = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$/:.")
    if value and all(c in allowed for c in value):
        return value
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render_settings(settings):
    lines = []
    for key in sorted(settings.keys()):
        value = settings[key]
        if isinstance(value, list):
            body = ", ".join(q(str(item)) for item in value)
            lines.append(f"\t\t\t\t{key} = ({body});\n")
        else:
            lines.append(f"\t\t\t\t{key} = {q(str(value))};\n")
    return "".join(lines)


def collect_swift(root):
    files = []
    for dirpath, dirs, filenames in os.walk(root):
        dirs[:] = sorted(d for d in dirs if not d.endswith(".xcassets"))
        for name in sorted(filenames):
            if name.endswith(".swift"):
                rel = os.path.relpath(os.path.join(dirpath, name), root)
                files.append(rel.replace(os.sep, "/"))
    return sorted(files)


COMMON_PROJECT_DEBUG = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION": "YES_AGGRESSIVE",
    "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_ENABLE_OBJC_WEAK": "YES",
    "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING": "YES",
    "CLANG_WARN_BOOL_CONVERSION": "YES",
    "CLANG_WARN_COMMA": "YES",
    "CLANG_WARN_CONSTANT_CONVERSION": "YES",
    "CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS": "YES",
    "CLANG_WARN_DIRECT_OBJC_ISA_USAGE": "YES_ERROR",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "CLANG_WARN_EMPTY_BODY": "YES",
    "CLANG_WARN_ENUM_CONVERSION": "YES",
    "CLANG_WARN_INFINITE_RECURSION": "YES",
    "CLANG_WARN_INT_CONVERSION": "YES",
    "CLANG_WARN_NON_LITERAL_NULL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF": "YES",
    "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_ROOT_CLASS": "YES_ERROR",
    "CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER": "YES",
    "CLANG_WARN_RANGE_LOOP_ANALYSIS": "YES",
    "CLANG_WARN_STRICT_PROTOTYPES": "YES",
    "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
    "CLANG_WARN_UNGUARDED_AVAILABILITY": "YES_AGGRESSIVE",
    "CLANG_WARN_UNREACHABLE_CODE": "YES",
    "CLANG_WARN__DUPLICATE_METHOD_MATCH": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_TESTABILITY": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "GCC_DYNAMIC_NO_PIC": "NO",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
    "GCC_WARN_ABOUT_RETURN_TYPE": "YES_ERROR",
    "GCC_WARN_UNDECLARED_SELECTOR": "YES",
    "GCC_WARN_UNINITIALIZED_AUTOS": "YES_AGGRESSIVE",
    "GCC_WARN_UNUSED_FUNCTION": "YES",
    "GCC_WARN_UNUSED_VARIABLE": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
    "MTL_FAST_MATH": "YES",
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}

COMMON_PROJECT_RELEASE = dict(COMMON_PROJECT_DEBUG)
COMMON_PROJECT_RELEASE.update({
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "MTL_ENABLE_DEBUG_INFO": "NO",
    "ONLY_ACTIVE_ARCH": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": "-O",
    "VALIDATE_PRODUCT": "YES",
})
COMMON_PROJECT_RELEASE.pop("ENABLE_TESTABILITY", None)
COMMON_PROJECT_RELEASE.pop("GCC_PREPROCESSOR_DEFINITIONS", None)
COMMON_PROJECT_RELEASE.pop("SWIFT_ACTIVE_COMPILATION_CONDITIONS", None)


def generate_project(project_dir, sources_dir, bundle_id, deployment_target, platform,
                     plist_rel, infoplist_project_path, resource_files, extra_target_settings,
                     app_name, project_name, product_name, package_products, known_regions=None):
    """生成一个单 target 的 App 工程。"""
    APP_NAME = app_name
    PRODUCT_NAME = product_name
    swift_files = collect_swift(sources_dir)

    project_debug = dict(COMMON_PROJECT_DEBUG)
    project_release = dict(COMMON_PROJECT_RELEASE)
    if platform == "ios":
        project_debug["SDKROOT"] = "iphoneos"
        project_debug["IPHONEOS_DEPLOYMENT_TARGET"] = deployment_target
        project_release["SDKROOT"] = "iphoneos"
        project_release["IPHONEOS_DEPLOYMENT_TARGET"] = deployment_target
    else:
        project_debug["SDKROOT"] = "macosx"
        project_debug["MACOSX_DEPLOYMENT_TARGET"] = deployment_target
        project_release["SDKROOT"] = "macosx"
        project_release["MACOSX_DEPLOYMENT_TARGET"] = deployment_target

    # ---------- 目录树 ----------
    tree = {"dirs": {}, "files": []}

    def add_node(rel_path):
        parts = rel_path.split("/")
        node = tree
        for part in parts[:-1]:
            node = node["dirs"].setdefault(part, {"dirs": {}, "files": []})
        node["files"].append(rel_path)

    for rel in swift_files + [plist_rel] + resource_files:
        add_node(rel)

    group_records = []

    def build_groups(node, key, name, path):
        gid = uid(platform + "-group", key)
        children = []
        for dir_name, sub in sorted(node["dirs"].items()):
            child_id = build_groups(sub, f"{key}/{dir_name}", dir_name, dir_name)
            children.append(child_id)
        for rel in sorted(node["files"]):
            children.append(uid(platform + "-file", rel))
        body = "".join(f"\t\t\t\t{child} /* child */,\n" for child in children)
        group_records.append(
            "\t\t{gid} /* {name} */ = {{\n"
            "\t\t\tisa = PBXGroup;\n"
            "\t\t\tchildren = (\n{body}\t\t\t);\n"
            "\t\t\tpath = {path};\n"
            "\t\t\tsourceTree = \"<group>\";\n"
            "\t\t}};\n".format(gid=gid, name=name, body=body, path=q(path))
        )
        return gid

    sources_group = build_groups(tree, "Sources", "Sources", "Sources")

    # ---------- ID ----------
    MAIN_GROUP = uid(platform + "-group", "MAIN")
    PRODUCTS_GROUP = uid(platform + "-group", "PRODUCTS")
    PACKAGE_GROUP = uid(platform + "-group", "PACKAGES")
    PRODUCT_REF = uid(platform + "-file", "product")
    TARGET_ID = uid(platform + "-target", APP_NAME)
    PROJECT_ID = uid(platform + "-project", APP_NAME)
    PROJECT_CONFIG_LIST = uid(platform + "-configlist", "project")
    TARGET_CONFIG_LIST = uid(platform + "-configlist", "target")
    SOURCES_PHASE = uid(platform + "-phase", "sources")
    FRAMEWORKS_PHASE = uid(platform + "-phase", "frameworks")
    RESOURCES_PHASE = uid(platform + "-phase", "resources")
    SOURCES_GROUP_ID = sources_group

    # ---------- PBXBuildFile / PBXFileReference ----------
    build_files = []
    file_refs = []
    source_build_ids = []

    for rel in swift_files:
        fid = uid(platform + "-file", rel)
        bid = uid(platform + "-build", rel)
        source_build_ids.append(bid)
        name = os.path.basename(rel)
        build_files.append(
            f"\t\t{bid} /* {name} in Sources */ = "
            f"{{isa = PBXBuildFile; fileRef = {fid} /* {name} */; }};\n"
        )
        file_refs.append(
            f"\t\t{fid} /* {name} */ = "
            f"{{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; "
            f"path = {q(name)}; sourceTree = \"<group>\"; }};\n"
        )

    resource_build_ids = []
    for rel in resource_files:
        fid = uid(platform + "-file", rel)
        bid = uid(platform + "-build", rel)
        resource_build_ids.append(bid)
        name = os.path.basename(rel)
        if name.endswith(".xcassets"):
            kind = "folder.assetcatalog"
        elif name.endswith(".xcstrings"):
            kind = "text.json.xcstrings"
        else:
            kind = "file"
        build_files.append(
            f"\t\t{bid} /* {name} in Resources */ = "
            f"{{isa = PBXBuildFile; fileRef = {fid} /* {name} */; }};\n"
        )
        file_refs.append(
            f"\t\t{fid} /* {name} */ = "
            f"{{isa = PBXFileReference; lastKnownFileType = {kind}; "
            f"path = {q(name)}; sourceTree = \"<group>\"; }};\n"
        )

    package_refs = {}
    package_objects = []
    product_refs = []
    product_objects = []
    framework_refs = []
    for package, product in package_products:
        if package not in package_refs:
            rel = os.path.relpath(os.path.join(REPO_DIR, "packages", package), project_dir)
            ref = uid(platform + "-pkgref", rel)
            label = f'{ref} /* XCLocalSwiftPackageReference "{rel}" */'
            package_refs[package] = label
            package_objects.append(
                f"\t\t{label} = {{\n"
                "\t\t\tisa = XCLocalSwiftPackageReference;\n"
                f"\t\t\trelativePath = {q(rel)};\n"
                "\t\t};\n"
            )

            if package.endswith("GRDB.swift-7.5.0") and not os.path.isdir(os.path.join(project_dir, rel)):
                package_objects[-1] = f'{ref} = {{isa = XCRemoteSwiftPackageReference; repositoryURL = "https://github.com/groue/GRDB.swift.git"; requirement = {{kind = exactVersion; version = 7.5.0; }}; }};\n'
        product_id = uid(platform + "-pkgproduct", product)
        product_label = f"{product_id} /* {product} */"
        product_refs.append(f"\t\t\t\t{product_label},\n")
        product_objects.append(
            f"\t\t{product_label} = {{\n"
            "\t\t\tisa = XCSwiftPackageProductDependency;\n"
            f"\t\t\tproductName = {q(product)};\n"
            f"\t\t\tpackage = {package_refs[package]};\n"
            "\t\t};\n"
        )
        # 保留原有业务 Kit 的 PBXBuildFile ID。
        build_id = uid(platform + "-build", "package" if product == "LeogotoCoolKit" else f"package-{product}")
        build_label = f"{build_id} /* {product} in Frameworks */"
        build_files.append(f"\t\t{build_label} = {{isa = PBXBuildFile; productRef = {product_label}; }};\n")
        framework_refs.append(f"\t\t\t\t{build_label},\n")

    plist_id = uid(platform + "-file", plist_rel)
    file_refs.append(
        f"\t\t{plist_id} /* Info.plist */ = "
        f"{{isa = PBXFileReference; lastKnownFileType = text.plist.xml; "
        f"path = \"Info.plist\"; sourceTree = \"<group>\"; }};\n"
    )

    file_refs.append(
        f"\t\t{PRODUCT_REF} /* {PRODUCT_NAME}.app */ = "
        f"{{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; "
        f"path = {q(PRODUCT_NAME + '.app')}; sourceTree = BUILT_PRODUCTS_DIR; }};\n"
    )

    # ---------- 目标构建设置 ----------
    target_settings = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        # 真机：填了 Team 才能自动生成描述文件；模拟器不需要
        **({"DEVELOPMENT_TEAM": development_team()} if development_team() else {}),
        "CURRENT_PROJECT_VERSION": current_build_number(),
        "ENABLE_PREVIEWS": "YES",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": infoplist_project_path,
        "INFOPLIST_KEY_CFBundleDisplayName": PRODUCT_NAME,
        "MARKETING_VERSION": MARKETING_VERSION,
        "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_VERSION": "5.0",
    }
    target_settings.update(extra_target_settings)
    target_settings.update({
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)",
                                    "@executable_path/Frameworks" if platform == "ios"
                                    else "@executable_path/../Frameworks"],
    })

    config_debug_id = uid(platform + "-config", "project/debug")
    config_release_id = uid(platform + "-config", "project/release")
    target_debug_id = uid(platform + "-config", "target/debug")
    target_release_id = uid(platform + "-config", "target/release")

    # ---------- 组装 ----------
    sections = []

    sections.append(
        "/* Begin PBXBuildFile section */\n"
        + "".join(build_files)
        + "/* End PBXBuildFile section */\n"
    )

    sections.append(
        "/* Begin PBXFileReference section */\n"
        + "".join(file_refs)
        + "/* End PBXFileReference section */\n"
    )

    sections.append(
        "/* Begin PBXFrameworksBuildPhase section */\n"
        f"\t\t{FRAMEWORKS_PHASE} /* Frameworks */ = {{\n"
        "\t\t\tisa = PBXFrameworksBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        "\t\t\tfiles = (\n"
        + "".join(framework_refs)
        + "\t\t\t);\n"
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        "\t\t};\n"
        "/* End PBXFrameworksBuildPhase section */\n"
    )

    sections.append(
        "/* Begin PBXGroup section */\n"
        f"\t\t{MAIN_GROUP} = {{\n"
        "\t\t\tisa = PBXGroup;\n"
        "\t\t\tchildren = (\n"
        f"\t\t\t\t{SOURCES_GROUP_ID} /* Sources */,\n"
        f"\t\t\t\t{PACKAGE_GROUP} /* Packages */,\n"
        f"\t\t\t\t{PRODUCTS_GROUP} /* Products */,\n"
        "\t\t\t);\n"
        "\t\t\tsourceTree = \"<group>\";\n"
        "\t\t};\n"
        f"\t\t{PRODUCTS_GROUP} /* Products */ = {{\n"
        "\t\t\tisa = PBXGroup;\n"
        "\t\t\tchildren = (\n"
        f"\t\t\t\t{PRODUCT_REF} /* {PRODUCT_NAME}.app */,\n"
        "\t\t\t);\n"
        "\t\t\tname = Products;\n"
        "\t\t\tsourceTree = \"<group>\";\n"
        "\t\t};\n"
        f"\t\t{PACKAGE_GROUP} /* Packages */ = {{\n"
        "\t\t\tisa = PBXGroup;\n"
        "\t\t\tchildren = (\n"
        "\t\t\t\t// 本地包由 packageProductDependencies 提供\n"
        "\t\t\t);\n"
        "\t\t\tname = Packages;\n"
        "\t\t\tsourceTree = \"<group>\";\n"
        "\t\t};\n"
        + "".join(group_records)
        + "/* End PBXGroup section */\n"
    )

    sections.append(
        "/* Begin PBXNativeTarget section */\n"
        f"\t\t{TARGET_ID} /* {APP_NAME} */ = {{\n"
        "\t\t\tisa = PBXNativeTarget;\n"
        "\t\t\tbuildConfigurationList = "
        f"{TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget \"{APP_NAME}\" */;\n"
        "\t\t\tbuildPhases = (\n"
        f"\t\t\t\t{SOURCES_PHASE} /* Sources */,\n"
        f"\t\t\t\t{FRAMEWORKS_PHASE} /* Frameworks */,\n"
        f"\t\t\t\t{RESOURCES_PHASE} /* Resources */,\n"
        "\t\t\t);\n"
        "\t\t\tbuildRules = (\n"
        "\t\t\t);\n"
        "\t\t\tdependencies = (\n"
        "\t\t\t);\n"
        f"\t\t\tname = {q(APP_NAME)};\n"
        "\t\t\tpackageProductDependencies = (\n"
        + "".join(product_refs)
        + "\t\t\t);\n"
        f"\t\t\tproductName = {q(PRODUCT_NAME)};\n"
        f"\t\t\tproductReference = {PRODUCT_REF} /* {PRODUCT_NAME}.app */;\n"
        "\t\t\tproductType = \"com.apple.product-type.application\";\n"
        "\t\t};\n"
        "/* End PBXNativeTarget section */\n"
    )

    sections.append(
        "/* Begin PBXProject section */\n"
        f"\t\t{PROJECT_ID} /* Project object */ = {{\n"
        "\t\t\tisa = PBXProject;\n"
        "\t\t\tattributes = {\n"
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
        "\t\t\t\tLastSwiftUpdateCheck = 1520;\n"
        "\t\t\t\tLastUpgradeCheck = 1520;\n"
        "\t\t\t\tTargetAttributes = {\n"
        f"\t\t\t\t\t{TARGET_ID} = {{\n"
        "\t\t\t\t\t\tCreatedOnToolsVersion = 15.2;\n"
        "\t\t\t\t\t};\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        f"\t\t\tbuildConfigurationList = {PROJECT_CONFIG_LIST} /* Build configuration list for PBXProject \"{APP_NAME}\" */;\n"
        "\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n"
        "\t\t\tdevelopmentRegion = en;\n"
        "\t\t\thasScannedForEncodings = 0;\n"
        "\t\t\tknownRegions = (\n"
        + "".join(f"\t\t\t\t{region},\n" for region in (known_regions or ["en", "Base"]))
        + "\t\t\t);\n"
        f"\t\t\tmainGroup = {MAIN_GROUP};\n"
        "\t\t\tpackageReferences = (\n"
        + "".join(f"\t\t\t\t{label},\n" for label in package_refs.values())
        + "\t\t\t);\n"
        f"\t\t\tproductRefGroup = {PRODUCTS_GROUP} /* Products */;\n"
        "\t\t\tprojectDirPath = \"\";\n"
        "\t\t\tprojectRoot = \"\";\n"
        "\t\t\ttargets = (\n"
        f"\t\t\t\t{TARGET_ID} /* {APP_NAME} */,\n"
        "\t\t\t);\n"
        "\t\t};\n"
        "/* End PBXProject section */\n"
    )

    sections.append(
        "/* Begin PBXResourcesBuildPhase section */\n"
        f"\t\t{RESOURCES_PHASE} /* Resources */ = {{\n"
        "\t\t\tisa = PBXResourcesBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        "\t\t\tfiles = (\n"
        + "".join(
            f"\t\t\t\t{uid(platform + '-build', rel)} /* {os.path.basename(rel)} in Resources */,\n"
            for rel in resource_files
        )
        + "\t\t\t);\n"
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        "\t\t};\n"
        "/* End PBXResourcesBuildPhase section */\n"
    )

    sections.append(
        "/* Begin PBXSourcesBuildPhase section */\n"
        f"\t\t{SOURCES_PHASE} /* Sources */ = {{\n"
        "\t\t\tisa = PBXSourcesBuildPhase;\n"
        "\t\t\tbuildActionMask = 2147483647;\n"
        "\t\t\tfiles = (\n"
        + "".join(
            f"\t\t\t\t{uid(platform + '-build', rel)} /* {os.path.basename(rel)} in Sources */,\n"
            for rel in swift_files
        )
        + "\t\t\t);\n"
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
        "\t\t};\n"
        "/* End PBXSourcesBuildPhase section */\n"
    )

    sections.append(
        "/* Begin XCBuildConfiguration section */\n"
        f"\t\t{config_debug_id} /* Debug */ = {{\n"
        "\t\t\tisa = XCBuildConfiguration;\n"
        "\t\t\tbuildSettings = {\n"
        + render_settings(project_debug)
        + "\t\t\t};\n"
        "\t\t\tname = Debug;\n"
        "\t\t};\n"
        f"\t\t{config_release_id} /* Release */ = {{\n"
        "\t\t\tisa = XCBuildConfiguration;\n"
        "\t\t\tbuildSettings = {\n"
        + render_settings(project_release)
        + "\t\t\t};\n"
        "\t\t\tname = Release;\n"
        "\t\t};\n"
        f"\t\t{target_debug_id} /* Debug */ = {{\n"
        "\t\t\tisa = XCBuildConfiguration;\n"
        "\t\t\tbuildSettings = {\n"
        + render_settings(target_settings)
        + "\t\t\t};\n"
        "\t\t\tname = Debug;\n"
        "\t\t};\n"
        f"\t\t{target_release_id} /* Release */ = {{\n"
        "\t\t\tisa = XCBuildConfiguration;\n"
        "\t\t\tbuildSettings = {\n"
        + render_settings(target_settings)
        + "\t\t\t};\n"
        "\t\t\tname = Release;\n"
        "\t\t};\n"
        "/* End XCBuildConfiguration section */\n"
    )

    sections.append(
        "/* Begin XCConfigurationList section */\n"
        f"\t\t{PROJECT_CONFIG_LIST} /* Build configuration list for PBXProject \"{APP_NAME}\" */ = {{\n"
        "\t\t\tisa = XCConfigurationList;\n"
        "\t\t\tbuildConfigurations = (\n"
        f"\t\t\t\t{config_debug_id} /* Debug */,\n"
        f"\t\t\t\t{config_release_id} /* Release */,\n"
        "\t\t\t);\n"
        "\t\t\tdefaultConfigurationIsVisible = 0;\n"
        "\t\t\tdefaultConfigurationName = Release;\n"
        "\t\t};\n"
        f"\t\t{TARGET_CONFIG_LIST} /* Build configuration list for PBXNativeTarget \"{APP_NAME}\" */ = {{\n"
        "\t\t\tisa = XCConfigurationList;\n"
        "\t\t\tbuildConfigurations = (\n"
        f"\t\t\t\t{target_debug_id} /* Debug */,\n"
        f"\t\t\t\t{target_release_id} /* Release */,\n"
        "\t\t\t);\n"
        "\t\t\tdefaultConfigurationIsVisible = 0;\n"
        "\t\t\tdefaultConfigurationName = Release;\n"
        "\t\t};\n"
        "/* End XCConfigurationList section */\n"
    )

    sections.append(
        "/* Begin XCLocalSwiftPackageReference section */\n"
        + "".join(package_objects)
        + "/* End XCLocalSwiftPackageReference section */\n"
    )

    sections.append(
        "/* Begin XCSwiftPackageProductDependency section */\n"
        + "".join(product_objects)
        + "/* End XCSwiftPackageProductDependency section */\n"
    )

    content = (
        "// !$*UTF8*$!\n"
        "{\n"
        "\tarchiveVersion = 1;\n"
        "\tclasses = {\n"
        "\t};\n"
        "\tobjectVersion = 56;\n"
        "\tobjects = {\n\n"
        + "\n".join(sections)
        + "\t};\n"
        f"\trootObject = {PROJECT_ID} /* Project object */;\n"
        "}\n"
    )

    proj_name = project_name
    project_bundle = f"{proj_name}.xcodeproj"
    os.makedirs(os.path.join(project_dir, project_bundle, "xcshareddata", "xcschemes"), exist_ok=True)
    with open(os.path.join(project_dir, project_bundle, "project.pbxproj"), "w", encoding="utf-8") as fh:
        fh.write(content)

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1520" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{TARGET_ID}" BuildableName="{PRODUCT_NAME}.app" BlueprintName="{APP_NAME}" ReferencedContainer="container:{project_bundle}"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"/>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{TARGET_ID}" BuildableName="{PRODUCT_NAME}.app" BlueprintName="{APP_NAME}" ReferencedContainer="container:{project_bundle}"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"/>
   <AnalyzeAction buildConfiguration="Debug"/>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""
    with open(os.path.join(project_dir, project_bundle, "xcshareddata", "xcschemes",
                           f"{proj_name}.xcscheme"), "w", encoding="utf-8") as fh:
        fh.write(scheme)

    return proj_name, len(swift_files)


def generate_workspace(relative_path, projects):
    path = os.path.join(REPO_DIR, relative_path)
    os.makedirs(path, exist_ok=True)
    refs = "".join(
        f'   <FileRef location = "group:{rel}"></FileRef>\n' for rel in projects
    )
    content = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Workspace\n'
        '   version = "1.0">\n'
        + refs +
        '</Workspace>\n'
    )
    data_path = os.path.join(path, "contents.xcworkspacedata")
    if os.path.isfile(data_path):
        with open(data_path, encoding="utf-8") as fh:
            if fh.read() == content:
                return
    with open(data_path, "w", encoding="utf-8") as fh:
        fh.write(content)
    print(f"generated: {relative_path}")


def generate_workspaces():
    all_projects = []
    for product, projects in PRODUCT_PROJECTS.items():
        generate_workspace(f"apps/{product}/{product}.xcworkspace", projects)
        all_projects.extend(f"{product}/{project}" for project in projects)
    generate_workspace(f"apps/{WORKSPACE_NAME}.xcworkspace", all_projects)


# 与 LeoDrop 一致的语言清单（LeoCore InterfaceLanguageCatalog 的 59 门 + Base）
KNOWN_REGIONS = [
    "Base", "en", "ar", "hy", "az", "eu", "be", "bn", "bg", "ca", "zh-HK", "zh-Hans",
    "zh-TW", "cs", "da", "nl", "en-IN", "et", "fil", "fi", "fr", "gl", "de", "el",
    "gu", "he", "hi", "hu", "id", "ga", "it", "ja", "ko", "ky", "lo", "lo-LA", "ms",
    "ml", "mn", "ne", "fa", "pl", "pt-BR", "pt-PT", "ro", "ru", "sr-Cyrl", "sr-Latn",
    "si", "sk", "sl", "es", "sv", "ta", "th", "tr", "uk", "ur", "uz", "vi",
]


def generate_memo():
    root = os.path.join(REPO_DIR, "apps", "LeoMemo", "leomemo-macos")
    return generate_project(
        project_dir=root, sources_dir=os.path.join(root, "Sources"),
        bundle_id="com.leogotomemo.app", deployment_target="13.0", platform="macos",
        plist_rel="Resources/Info.plist", infoplist_project_path="Sources/Resources/Info.plist",
        resource_files=["Resources/Assets.xcassets", "Resources/PrivacyInfo.xcprivacy",
                        "Resources/Localizable.xcstrings"],
        known_regions=KNOWN_REGIONS,
        extra_target_settings={
            "CODE_SIGN_ENTITLEMENTS": "LeoMemo.entitlements", "ENABLE_HARDENED_RUNTIME": "YES",
            "COMBINE_HIDPI_IMAGES": "YES", "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1",
        },
        app_name="LeoMemo", project_name="LeoMemo-MacOS", product_name="LeoMemo",
        package_products=(("LeogotoMemoKit", "LeogotoMemoKit"), ("LeoCommon", "LeoCore"),
                          ("LeoCommon", "LeoUI"), ("LeoAgent", "LeoAgent")),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workspaces-only", action="store_true", help="只生成工作区，保留现有 Xcode 工程")
    parser.add_argument("--memo-only", action="store_true", help="只生成 LeoMemo 工程和工作区入口")
    parser.add_argument("--signal-only", action="store_true")
    args = parser.parse_args()
    if args.workspaces_only:
        generate_workspaces()
        return

    root = os.path.join(REPO_DIR, "apps", "LeoSignal", "leosignal-macos")
    if not args.memo_only:
        generate_project(root, os.path.join(root,"Sources"), "com.leogotoplay.LeoSignal", "14.0", "macos",
            "Resources/Info.plist", "Sources/Resources/Info.plist", ["Resources/feed.py", "Resources/backfill.py"],
            {"MARKETING_VERSION":"1.0","CURRENT_PROJECT_VERSION":"1"},
            "LeoSignal","LeoSignal","LeoSignal", (("LeoCommon","LeoUI"), ("LeoCommon","LeoCore"),
            ("../apps/LeoSignal/GRDB.swift-7.5.0","GRDB")))
    if args.signal_only:
        generate_workspaces()
        return
    memo = generate_memo()
    if args.memo_only:
        generate_workspaces()
        return

    ios = generate_project(
        project_dir=os.path.join(REPO_DIR, "apps", "LeoCool", "leocool-ios"),
        sources_dir=os.path.join(REPO_DIR, "apps", "LeoCool", "leocool-ios", "Sources"),
        bundle_id="com.leogotocool.app",
        deployment_target="16.0",
        platform="ios",
        plist_rel="Resources/Info.plist",
        infoplist_project_path="Sources/Resources/Info.plist",
        resource_files=[
            "Resources/Assets.xcassets",
            "Resources/PrivacyInfo.xcprivacy",
            "Resources/Localizable.xcstrings",
            # Info.plist 里 UILaunchStoryboardName = LaunchScreen，必须真的打进包里，
            # 否则 iPad 多任务 + 缺启动图，上传时会被 App Store Connect 直接拒收。
            "Resources/LaunchScreen.storyboard",
        ],
        known_regions=KNOWN_REGIONS,
        extra_target_settings={"TARGETED_DEVICE_FAMILY": "1,2"},
        app_name="LeoCool",
        project_name="LeoCool-iOS",
        product_name="LeoCool",
        package_products=COOL_PACKAGE_PRODUCTS,
    )
    mac = generate_project(
        project_dir=os.path.join(REPO_DIR, "apps", "LeoCool", "leocool-macos"),
        sources_dir=os.path.join(REPO_DIR, "apps", "LeoCool", "leocool-macos", "Sources"),
        bundle_id="com.leogotocool.app",
        deployment_target="13.0",
        platform="macos",
        plist_rel="Resources/Info.plist",
        infoplist_project_path="Sources/Resources/Info.plist",
        resource_files=[
            "Resources/Assets.xcassets",
            "Resources/PrivacyInfo.xcprivacy",
            "Resources/zh-Hans.lproj/InfoPlist.strings",
            "Resources/Localizable.xcstrings",
        ],
        known_regions=KNOWN_REGIONS,
        extra_target_settings={
            "CODE_SIGN_STYLE": "Automatic",
            "CODE_SIGN_ENTITLEMENTS": "LeogotoPlay.entitlements",
            "ENABLE_HARDENED_RUNTIME": "YES",
            "COMBINE_HIDPI_IMAGES": "YES",
        },
        app_name="LeoCool",
        project_name="LeoCool-MacOS",
        product_name="LeoCool",
        package_products=COOL_PACKAGE_PRODUCTS,
    )
    generate_workspaces()
    for name, count in (ios, mac, memo):
        print(f"generated: {name} ({count} swift files)")


if __name__ == "__main__":
    main()
