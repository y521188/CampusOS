"""Compile Android debug sources and resources without building an APK."""
import os
from pathlib import Path
import subprocess


def compile_android():
    root = Path(__file__).resolve().parents[1]
    # Flutter generates local.properties and the ignored Gradle wrapper on fresh checkouts.
    flutter = "flutter.bat" if os.name == "nt" else "flutter"
    subprocess.run([flutter, "build", "apk", "--debug", "--config-only", "--no-pub"],
                   cwd=root, check=True)
    wrapper = root / "android" / ("gradlew.bat" if os.name == "nt" else "gradlew")
    # Compile through D8 and process all packaged inputs. Do not assemble
    # or sign an APK in routine CI. Use explicit tasks so failures propagate.
    tasks = [
        "DebugMinSdkCheck", "compileDebugKotlin", "compileDebugJavaWithJavac", "processDebugResources",
        "checkDebugDuplicateClasses", "mergeDebugJavaResource",
        "compileFlutterBuildDebug", "copyFlutterAssetsDebug", "compressDebugAssets",
        "l8DexDesugarLibDebug", "desugarDebugFileDependencies", "dexBuilderDebug",
        "mergeDebugGlobalSynthetics", "mergeExtDexDebug", "mergeLibDexDebug",
        "mergeProjectDexDebug", "mergeDebugNativeDebugMetadata",
        "mergeDebugNativeLibs", "stripDebugDebugSymbols",
        "validateSigningDebug", "writeDebugAppMetadata", "writeDebugSigningConfigVersions",
    ]
    subprocess.run([wrapper, *[":app:" + task for task in tasks]], cwd=root / "android", check=True)


if __name__ == "__main__":
    from check import require_review_phase
    require_review_phase()
    compile_android()
