#!/usr/bin/env python3
"""Generate MobileIDE.xcodeproj/project.pbxproj from the source tree.

The Xcode project is a committed build artifact generated from the files in
`MobileIDE/` and `MobileIDETests/`. This keeps the project file small, reviewable
and impossible to drift from the source tree.

Usage:
    python3 Scripts/generate-project.py           # write project.pbxproj
    python3 Scripts/generate-project.py --check   # fail if regeneration differs
"""
from __future__ import annotations

import hashlib
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT_NAME = "MobileIDE"
APP_TARGET = "MobileIDE"
TEST_TARGET = "MobileIDETests"
BUNDLE_ID = "dev.mobileide.MobileIDE"
MARKETING_VERSION = "1.0.0"
BUILD_NUMBER = "1"
DEPLOYMENT_TARGET = "16.0"
SWIFT_VERSION = "5.0"

APP_DIR = "MobileIDE"
TEST_DIR = "MobileIDETests"
SUPPORT_DIR = f"{APP_DIR}/Support"
INFO_PLIST = f"{APP_DIR}/Support/Info.plist"

# Directories that should be copied into the app bundle verbatim (as folder
# references) instead of being walked file by file.
FOLDER_REFERENCES = {
    f"{APP_DIR}/Resources/editor",
}

FILE_TYPES = {
    ".swift": "sourcecode.swift",
    ".h": "sourcecode.c.h",
    ".c": "sourcecode.c.c",
    ".m": "sourcecode.c.objc",
    ".plist": "text.plist.xml",
    ".entitlements": "text.plist.entitlements",
    ".xcassets": "folder.assetcatalog",
    ".json": "text.json",
    ".md": "net.daringfireball.markdown",
    ".html": "text.html",
    ".css": "text.css",
    ".js": "sourcecode.javascript",
    ".ts": "sourcecode.javascript",
    ".txt": "text",
    ".strings": "text.plist.strings",
    ".xcconfig": "text.xcconfig",
    ".storyboard": "file.storyboard",
    ".xib": "file.xib",
}
NON_SOURCE_EXTENSIONS = {".swift"}

# Binary/Swift packages linked into the app target. Versions are pinned so a
# clean CI checkout resolves exactly what a local build resolves.
PACKAGES = [
    {
        "name": "GitKit",
        "product": "GitKit",
        "url": "https://github.com/Lakr233/libgit2.xcframework.git",
        "kind": "exactVersion",
        "version": "1.0.0",
    },
    {
        "name": "ZIPFoundation",
        "product": "ZIPFoundation",
        "url": "https://github.com/weichsel/ZIPFoundation.git",
        "kind": "upToNextMajorVersion",
        "version": "0.9.19",
    },
]


def uid(key: str) -> str:
    return hashlib.md5(key.encode("utf-8")).hexdigest()[:24].upper()


def quote(value: str) -> str:
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_$./")
    if value and all(c in safe for c in value):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def read_text(path: str) -> str:
    with open(path, "r", encoding="utf-8") as handle:
        return handle.read()


class ProjectBuilder:
    def __init__(self) -> None:
        self.file_refs: dict[str, str] = {}
        self.build_files: dict[str, str] = {}
        self.groups: dict[str, str] = {}
        self.sections: dict[str, list[str]] = {}

    def section(self, name: str) -> list[str]:
        return self.sections.setdefault(name, [])

    # -- files ---------------------------------------------------------
    def file_ref(self, rel_path: str, file_type: str, path: str | None = None) -> str:
        key = f"file:{rel_path}"
        if key in self.file_refs:
            return self.file_refs[key]
        identifier = uid(key)
        self.file_refs[key] = identifier
        actual = path if path is not None else os.path.basename(rel_path)
        self.section("PBXFileReference").append(
            f"\t\t{identifier} /* {os.path.basename(rel_path)} */ = "
            f'{{isa = PBXFileReference; lastKnownFileType = {file_type}; '
            f'path = {quote(actual)}; sourceTree = "<group>"; }};'
        )
        return identifier

    def build_file(self, rel_path: str, file_ref: str, phase: str) -> str:
        key = f"build:{phase}:{rel_path}"
        if key in self.build_files:
            return self.build_files[key]
        identifier = uid(key)
        self.build_files[key] = identifier
        self.section("PBXBuildFile").append(
            f"\t\t{identifier} /* {os.path.basename(rel_path)} in {phase} */ = "
            f"{{isa = PBXBuildFile; fileRef = {file_ref}; }};"
        )
        return identifier

    # -- groups --------------------------------------------------------
    def build_group(self, rel_dir: str, sources_phase: str | None, resources_phase: str | None) -> str:
        """Create a PBXGroup for rel_dir and return its object identifier."""
        path_key = rel_dir if rel_dir else "root"
        group_id = uid(f"group:{path_key}")
        self.groups[path_key] = group_id
        children: list[str] = []
        absolute = os.path.join(ROOT, rel_dir) if rel_dir else ROOT

        entries = sorted(
            (entry for entry in os.listdir(absolute) if entry != ".DS_Store"),
            key=lambda entry: (not os.path.isdir(os.path.join(absolute, entry)), entry.lower()),
        )
        for entry in entries:
            rel_path = f"{rel_dir}/{entry}" if rel_dir else entry
            full_path = os.path.join(ROOT, rel_path)
            if entry.startswith(".") or entry in {"__pycache__"}:
                continue
            if os.path.isdir(full_path):
                if rel_path in FOLDER_REFERENCES:
                    resource_id = self.file_ref(rel_path, "folder")
                    self.add_resource_build(rel_path, resource_id, resources_phase, entry)
                    children.append(resource_id)
                elif rel_path == f"{APP_DIR}/Resources/Assets.xcassets":
                    resource_id = self.file_ref(rel_path, "folder.assetcatalog")
                    self.add_resource_build(rel_path, resource_id, resources_phase, entry)
                    children.append(resource_id)
                else:
                    children.append(self.build_group(rel_path, sources_phase, resources_phase))
                continue
            if rel_path == INFO_PLIST:
                children.append(self.file_ref(rel_path, "text.plist.xml"))
                continue
            if entry.endswith(".entitlements"):
                children.append(self.file_ref(rel_path, "text.plist.entitlements"))
                continue
            extension = os.path.splitext(entry)[1].lower()
            file_type = FILE_TYPES.get(extension, "text")
            file_id = self.file_ref(rel_path, file_type)
            if extension == ".swift" and sources_phase:
                build_id = self.build_file(rel_path, file_id, "Sources")
                self.section(f"__files__{sources_phase}").append(f"\t\t\t\t{build_id} /* {entry} */,")
            elif resources_phase and extension not in NON_SOURCE_EXTENSIONS:
                build_id = self.build_file(rel_path, file_id, "Resources")
                self.section(f"__files__{resources_phase}").append(f"\t\t\t\t{build_id} /* {entry} */,")
            children.append(file_id)

        group_name = os.path.basename(rel_dir) if rel_dir else "MobileIDE"
        group_path = f" path = {quote(group_name)};" if rel_dir else ""
        children_list = "".join(f"\n\t\t\t\t{child}," for child in children)
        self.section("PBXGroup").append(
            f"\t\t{group_id} /* {group_name} */ = {{isa = PBXGroup; children = ({children_list}\n\t\t\t);"
            f"{group_path} sourceTree = \"<group>\"; }};"
        )
        return group_id

    def build_file_phase(self, phase: str, phase_name: str, build_id: str, name: str) -> None:
        self.section(f"__files__{phase_name}").append(f"\t\t\t\t{build_id} /* {name} */,")

    def add_resource_build(self, rel_path: str, file_ref: str, resources_phase: str | None, name: str) -> None:
        """Adds a folder/asset reference to the app's Copy Bundle Resources phase."""
        if not resources_phase:
            return
        build_id = self.build_file(rel_path, file_ref, "Resources")
        entries = self.section(f"__files__{resources_phase}")
        line = f"\t\t\t\t{build_id} /* {name} */,"
        if line not in entries:
            entries.append(line)

    # -- rendering -----------------------------------------------------
    def render(self) -> str:
        objects: list[str] = []
        order = [
            "PBXBuildFile",
            "PBXContainerItemProxy",
            "PBXFileReference",
            "PBXFileSystemSynchronizedRootGroup",
            "PBXFrameworksBuildPhase",
            "PBXGroup",
            "PBXNativeTarget",
            "PBXProject",
            "PBXResourcesBuildPhase",
            "PBXSourcesBuildPhase",
            "PBXTargetDependency",
            "XCBuildConfiguration",
            "XCConfigurationList",
            "XCRemoteSwiftPackageReference",
            "XCSwiftPackageProductDependency",
        ]
        for name in order:
            entries = self.sections.get(name)
            if not entries:
                continue
            objects.append(f"/* Begin {name} section */")
            objects.extend(entries)
            objects.append(f"/* End {name} section */")
            objects.append("")
        body = "\n".join(objects)
        return (
            "// !$*UTF8*$!\n"
            "{\n"
            "\tarchiveVersion = 1;\n"
            "\tclasses = {\n\t};\n"
            "\tobjectVersion = 56;\n"
            "\tobjects = {\n\n"
            f"{body}\n"
            "\t};\n"
            f"\trootObject = {uid('project')} /* Project object */;\n"
            "}\n"
        )


def build() -> str:
    builder = ProjectBuilder()

    sources_app = uid("phase:sources:app")
    frameworks_app = uid("phase:frameworks:app")
    resources_app = uid("phase:resources:app")
    sources_tests = uid("phase:sources:tests")
    frameworks_tests = uid("phase:frameworks:tests")
    resources_tests = uid("phase:resources:tests")
    target_app = uid("target:app")
    target_tests = uid("target:tests")
    product_app = uid("product:app")
    product_tests = uid("product:tests")
    config_list_project = uid("configlist:project")
    config_list_app = uid("configlist:app")
    config_list_tests = uid("configlist:tests")

    # Swift package references and products linked into the app.
    package_refs: list[str] = []
    package_products: list[str] = []
    package_builds: list[str] = []
    for package in PACKAGES:
        ref_id = uid(f"package:{package['url']}")
        product_id = uid(f"package-product:{package['name']}")
        build_id = uid(f"package-build:{package['name']}")
        package_refs.append(ref_id)
        package_products.append(product_id)
        builder.section("XCRemoteSwiftPackageReference").append(
            f"\t\t{ref_id} /* XCRemoteSwiftPackageReference \"{package['name']}\" */ = "
            "{isa = XCRemoteSwiftPackageReference; "
            f"repositoryURL = {quote(package['url'])}; "
            "requirement = {"
            f"kind = {package['kind']}; "
            f"{'version' if package['kind'] == 'exactVersion' else 'minimumVersion'} = {package['version']}; "
            "}; };"
        )
        builder.section("XCSwiftPackageProductDependency").append(
            f"\t\t{product_id} /* {package['name']} */ = {{isa = XCSwiftPackageProductDependency; "
            f"package = {ref_id} /* XCRemoteSwiftPackageReference \"{package['name']}\" */; "
            f"productName = {package['name']}; }};"
        )
        builder.section("PBXBuildFile").append(
            f"\t\t{build_id} /* {package['name']} in Frameworks */ = "
            f"{{isa = PBXBuildFile; productRef = {product_id} /* {package['name']} */; }};"
        )
        package_builds.append(
            f"\t\t\t\t{build_id} /* {package['name']} */,"
        )

    # File references for build products.
    builder.section("PBXFileReference").append(
        f"\t\t{product_app} /* MobileIDE.app */ = {{isa = PBXFileReference; "
        'explicitFileType = wrapper.application; includeInIndex = 0; '
        'path = MobileIDE.app; sourceTree = BUILT_PRODUCTS_DIR; };'
    )
    builder.section("PBXFileReference").append(
        f"\t\t{product_tests} /* MobileIDETests.xctest */ = {{isa = PBXFileReference; "
        'explicitFileType = wrapper.cfbundle; includeInIndex = 0; '
        'path = MobileIDETests.xctest; sourceTree = BUILT_PRODUCTS_DIR; };'
    )

    # Groups.
    app_group = builder.build_group(APP_DIR, sources_app, resources_app)
    tests_group = builder.build_group(TEST_DIR, sources_tests, resources_tests)
    products_group = uid("group:Products")
    main_group = uid("group:main")

    builder.section("PBXGroup").append(
        f"\t\t{products_group} /* Products */ = {{isa = PBXGroup; children = (\n"
        f"\t\t\t\t{product_app} /* MobileIDE.app */,\n"
        f"\t\t\t\t{product_tests} /* MobileIDETests.xctest */,\n"
        "\t\t\t); name = Products; sourceTree = \"<group>\"; };"
    )
    builder.section("PBXGroup").append(
        f"\t\t{main_group} = {{isa = PBXGroup; children = (\n"
        f"\t\t\t\t{app_group} /* MobileIDE */,\n"
        f"\t\t\t\t{tests_group} /* MobileIDETests */,\n"
        f"\t\t\t\t{products_group} /* Products */,\n"
        "\t\t\t); sourceTree = \"<group>\"; };"
    )

    # Build phases.
    def phase_entries(identifier: str, extra: list[str] | None = None) -> str:
        entries = builder.sections.get(f"__files__{identifier}", []) + (extra or [])
        if not entries:
            return ""
        return "\n" + "\n".join(entries) + "\n\t\t\t"

    for identifier, name, extra in (
        (sources_app, "Sources", None),
        (frameworks_app, "Frameworks", package_builds),
        (resources_app, "Resources", None),
        (sources_tests, "Sources", None),
        (frameworks_tests, "Frameworks", None),
        (resources_tests, "Resources", None),
    ):
        isa = {
            "Sources": "PBXSourcesBuildPhase",
            "Frameworks": "PBXFrameworksBuildPhase",
            "Resources": "PBXResourcesBuildPhase",
        }[name]
        builder.section(isa).append(
            f"\t\t{identifier} = {{isa = {isa}; buildActionMask = 2147483647; files = ({phase_entries(identifier, extra)}); "
            "runOnlyForDeploymentPostprocessing = 0; };"
        )

    # Native targets.
    package_dependencies = "".join(
        f"\t\t\t\t{product} /* {package['name']} */,\n"
        for product, package in zip(package_products, PACKAGES)
    )
    builder.section("PBXNativeTarget").append(
        f"\t\t{target_app} /* MobileIDE */ = {{isa = PBXNativeTarget; "
        f"buildConfigurationList = {config_list_app}; "
        f"buildPhases = (\n\t\t\t\t{sources_app} /* Sources */,\n\t\t\t\t{frameworks_app} /* Frameworks */,\n\t\t\t\t{resources_app} /* Resources */,\n\t\t\t); "
        "buildRules = (\n\t\t\t); dependencies = (\n\t\t\t); name = MobileIDE; productName = MobileIDE; "
        f"packageProductDependencies = (\n{package_dependencies}\t\t\t); "
        f"productReference = {product_app} /* MobileIDE.app */; productType = \"com.apple.product-type.application\"; }};"
    )
    builder.section("PBXNativeTarget").append(
        f"\t\t{target_tests} /* MobileIDETests */ = {{isa = PBXNativeTarget; "
        f"buildConfigurationList = {config_list_tests}; "
        f"buildPhases = (\n\t\t\t\t{sources_tests} /* Sources */,\n\t\t\t\t{frameworks_tests} /* Frameworks */,\n\t\t\t\t{resources_tests} /* Resources */,\n\t\t\t); "
        f"buildRules = (\n\t\t\t); dependencies = (\n\t\t\t\t{dependency(tests=True)} /* PBXTargetDependency */,\n\t\t\t); "
        "name = MobileIDETests; productName = MobileIDETests; "
        f"productReference = {product_tests} /* MobileIDETests.xctest */; productType = \"com.apple.product-type.bundle.unit-test\"; }};"
    )

    # Target dependency (test bundle depends on app).
    proxy = uid("proxy:tests")
    builder.section("PBXContainerItemProxy").append(
        f"\t\t{proxy} /* PBXContainerItemProxy */ = {{isa = PBXContainerItemProxy; "
        f"containerPortal = {uid('project')} /* Project object */; proxyType = 1; "
        f"remoteGlobalIDString = {target_app}; remoteInfo = MobileIDE; }};"
    )
    builder.section("PBXTargetDependency").append(
        f"\t\t{dependency(tests=True)} /* PBXTargetDependency */ = {{isa = PBXTargetDependency; "
        f"target = {target_app} /* MobileIDE */; targetProxy = {proxy} /* PBXContainerItemProxy */; }};"
    )

    # Project object.
    package_references = "".join(
        f"\t\t\t\t{ref} /* XCRemoteSwiftPackageReference \"{package['name']}\" */,\n"
        for ref, package in zip(package_refs, PACKAGES)
    )
    builder.section("PBXProject").append(
        f"\t\t{uid('project')} /* Project object */ = {{isa = PBXProject; "
        "attributes = {\n"
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;\n"
        "\t\t\t\tLastSwiftUpdateCheck = 1600;\n"
        "\t\t\t\tLastUpgradeCheck = 1600;\n"
        "\t\t\t\tTargetAttributes = {\n"
        f"\t\t\t\t\t{target_app} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n\t\t\t\t\t}};\n"
        f"\t\t\t\t\t{target_tests} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;\n"
        f"\t\t\t\t\t\tTestTargetID = {target_app};\n\t\t\t\t\t}};\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        f"\t\t\tbuildConfigurationList = {config_list_project};\n"
        "\t\t\tcompatibilityVersion = \"Xcode 14.0\";\n"
        "\t\t\tdevelopmentRegion = en;\n"
        "\t\t\thasScannedForEncodings = 0;\n"
        "\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n"
        f"\t\t\tmainGroup = {main_group};\n"
        "\t\t\tproductRefGroup = " + products_group + " /* Products */;\n"
        "\t\t\tpackageReferences = (\n" + package_references + "\t\t\t);\n"
        "\t\t\tprojectDirPath = \"\";\n"
        "\t\t\tprojectRoot = \"\";\n"
        f"\t\t\ttargets = (\n\t\t\t\t{target_app} /* MobileIDE */,\n\t\t\t\t{target_tests} /* MobileIDETests */,\n\t\t\t);\n"
        "\t\t};"
    )

    # Build configurations.
    project_debug = uid("config:project:debug")
    project_release = uid("config:project:release")
    app_debug = uid("config:app:debug")
    app_release = uid("config:app:release")
    tests_debug = uid("config:tests:debug")
    tests_release = uid("config:tests:release")

    shared_debug = """
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ANALYZER_NONNULL = YES;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CLANG_WARN_BOOL_CONVERSION = YES;
				CLANG_WARN_COMMA = YES;
				CLANG_WARN_CONSTANT_CONVERSION = YES;
				CLANG_WARN_DOCUMENTATION_COMMENTS = YES;
				CLANG_WARN_EMPTY_BODY = YES;
				CLANG_WARN_ENUM_CONVERSION = YES;
				CLANG_WARN_INFINITE_RECURSION = YES;
				CLANG_WARN_INT_CONVERSION = YES;
				CLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
				CLANG_WARN_OBJC_ROOT_CLASS = YES;
				CLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
				CLANG_WARN_STRICT_PROTOTYPES = YES;
				CLANG_WARN_SUSPICIOUS_MOVE = YES;
				CLANG_WARN_UNREACHABLE_CODE = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_TESTABILITY = YES;
				GCC_C_LANGUAGE_STANDARD = gnu17;
				GCC_NO_COMMON_BLOCKS = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				GCC_PREPROCESSOR_DEFINITIONS = (
					"DEBUG=1",
					"$(inherited)",
				);
				IPHONEOS_DEPLOYMENT_TARGET = 16.0;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = iphoneos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_STRICT_CONCURRENCY = minimal;"""

    shared_release = """
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ANALYZER_NONNULL = YES;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CLANG_WARN_BOOL_CONVERSION = YES;
				CLANG_WARN_COMMA = YES;
				CLANG_WARN_CONSTANT_CONVERSION = YES;
				CLANG_WARN_DOCUMENTATION_COMMENTS = YES;
				CLANG_WARN_EMPTY_BODY = YES;
				CLANG_WARN_ENUM_CONVERSION = YES;
				CLANG_WARN_INFINITE_RECURSION = YES;
				CLANG_WARN_INT_CONVERSION = YES;
				CLANG_WARN_OBJC_LITERAL_CONVERSION = YES;
				CLANG_WARN_OBJC_ROOT_CLASS = YES;
				CLANG_WARN_RANGE_LOOP_ANALYSIS = YES;
				CLANG_WARN_STRICT_PROTOTYPES = YES;
				CLANG_WARN_SUSPICIOUS_MOVE = YES;
				CLANG_WARN_UNREACHABLE_CODE = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				ENABLE_NS_ASSERTIONS = NO;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				GCC_C_LANGUAGE_STANDARD = gnu17;
				GCC_NO_COMMON_BLOCKS = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 16.0;
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_OPTIMIZATION_LEVEL = "-O";
				SWIFT_STRICT_CONCURRENCY = minimal;
				VALIDATE_PRODUCT = YES;"""

    app_settings = f"""
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = {BUILD_NUMBER};
				ENABLE_DEBUG_DYLIB = NO;
				ENABLE_PREVIEWS = NO;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = {INFO_PLIST};
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = {MARKETING_VERSION};
				MOBILEIDE_COMMIT = "";
				PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SUPPORTS_MACCATALYST = NO;
				SWIFT_VERSION = {SWIFT_VERSION};
				TARGETED_DEVICE_FAMILY = 1;"""

    test_settings = f"""
				BUNDLE_LOADER = "$(TEST_HOST)";
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = {BUILD_NUMBER};
				GENERATE_INFOPLIST_FILE = YES;
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				MARKETING_VERSION = {MARKETING_VERSION};
				PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID}.tests;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_VERSION = {SWIFT_VERSION};
				TARGETED_DEVICE_FAMILY = 1;
				TEST_HOST = "$(BUILT_PRODUCTS_DIR)/MobileIDE.app/MobileIDE";"""

    for identifier, name, settings in (
        (project_debug, "Debug", shared_debug),
        (project_release, "Release", shared_release),
    ):
        builder.section("XCBuildConfiguration").append(
            f"\t\t{identifier} /* {name} */ = {{isa = XCBuildConfiguration; buildSettings = {{{settings}\n\t\t\t}}; name = {name}; }};"
        )
    for identifier, name, settings in (
        (app_debug, "Debug", app_settings),
        (app_release, "Release", app_settings),
        (tests_debug, "Debug", test_settings),
        (tests_release, "Release", test_settings),
    ):
        builder.section("XCBuildConfiguration").append(
            f"\t\t{identifier} /* {name} */ = {{isa = XCBuildConfiguration; buildSettings = {{{settings}\n\t\t\t}}; name = {name}; }};"
        )

    for list_id, debug, release, label in (
        (config_list_project, project_debug, project_release, "Project"),
        (config_list_app, app_debug, app_release, "MobileIDE"),
        (config_list_tests, tests_debug, tests_release, "MobileIDETests"),
    ):
        builder.section("XCConfigurationList").append(
            f"\t\t{list_id} /* Build configuration list for {label} */ = {{isa = XCConfigurationList; "
            f"buildConfigurations = (\n\t\t\t\t{debug} /* Debug */,\n\t\t\t\t{release} /* Release */,\n\t\t\t); "
            "defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; };"
        )

    return builder.render()


def dependency(tests: bool = False) -> str:
    return uid("dependency:tests")


SCHEME_TEMPLATE = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target}"
               BuildableName = "MobileIDE.app"
               BlueprintName = "MobileIDE"
               ReferencedContainer = "container:MobileIDE.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target}"
               BuildableName = "MobileIDETests.xctest"
               BlueprintName = "MobileIDETests"
               ReferencedContainer = "container:MobileIDE.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target}"
            BuildableName = "MobileIDE.app"
            BlueprintName = "MobileIDE"
            ReferencedContainer = "container:MobileIDE.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target}"
            BuildableName = "MobileIDE.app"
            BlueprintName = "MobileIDE"
            ReferencedContainer = "container:MobileIDE.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def workspace_data() -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<Workspace version = "1.0">\n'
        "   <FileRef\n"
        '      location = "self:">\n'
        "   </FileRef>\n"
        "</Workspace>\n"
    )


def main() -> int:
    check = "--check" in sys.argv
    project_dir = os.path.join(ROOT, f"{PROJECT_NAME}.xcodeproj")
    scheme_dir = os.path.join(project_dir, "xcshareddata", "xcschemes")
    workspace_dir = os.path.join(project_dir, "project.xcworkspace")
    pbxproj_path = os.path.join(project_dir, "project.pbxproj")
    scheme_path = os.path.join(scheme_dir, f"{PROJECT_NAME}.xcscheme")
    workspace_path = os.path.join(workspace_dir, "contents.xcworkspacedata")

    rendered = build()
    scheme = SCHEME_TEMPLATE.format(
        app_target=uid("target:app"), test_target=uid("target:tests")
    )

    if check:
        failures = []
        for path, expected in (
            (pbxproj_path, rendered),
            (scheme_path, scheme),
            (workspace_path, workspace_data()),
        ):
            try:
                actual = read_text(path)
            except FileNotFoundError:
                failures.append(f"missing {os.path.relpath(path, ROOT)}")
                continue
            if actual != expected:
                failures.append(f"out of date: {os.path.relpath(path, ROOT)}")
        if failures:
            print("Project is out of date. Run: python3 Scripts/generate-project.py")
            for failure in failures:
                print(f"  - {failure}")
            return 1
        print("Xcode project is up to date.")
        return 0

    os.makedirs(scheme_dir, exist_ok=True)
    os.makedirs(workspace_dir, exist_ok=True)
    with open(pbxproj_path, "w", encoding="utf-8") as handle:
        handle.write(rendered)
    with open(scheme_path, "w", encoding="utf-8") as handle:
        handle.write(scheme)
    with open(workspace_path, "w", encoding="utf-8") as handle:
        handle.write(workspace_data())
    print(f"Wrote {os.path.relpath(pbxproj_path, ROOT)} ({len(rendered)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
