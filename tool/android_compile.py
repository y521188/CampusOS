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
    subprocess.run([wrapper, ":app:compileDebugKotlin", ":app:compileDebugJavaWithJavac",
                    ":app:processDebugResources", ":app:checkDebugDuplicateClasses",
                    ":app:mergeDebugAssets", ":app:mergeDebugJavaResource",
                    ":app:mergeDebugNativeLibs"], cwd=root / "android", check=True)


if __name__ == "__main__":
    compile_android()
