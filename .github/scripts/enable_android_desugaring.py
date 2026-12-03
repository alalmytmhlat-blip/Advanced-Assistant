from pathlib import Path
import re

app = Path("android/app")
gradle = next((p for p in (app / "build.gradle.kts", app / "build.gradle") if p.exists()), None)
if gradle is None:
    raise SystemExit("android/app Gradle file was not generated")

src = gradle.read_text(encoding="utf-8")
kts = gradle.suffix == ".kts"

def block_bounds(source, pattern):
    match = re.search(pattern, source)
    if not match:
        return None
    opening = source.find("{", match.start(), match.end())
    depth = 0
    for i in range(opening, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return opening, i
    raise SystemExit("Unbalanced Gradle braces")

android = block_bounds(src, r"\\bandroid\\s*\\{")
if android is None:
    raise SystemExit("android { } block not found")
a_open, a_close = android

compile_block = block_bounds(src[a_open:a_close+1], r"\\bcompileOptions\\s*\\{")
if compile_block:
    c_open, c_close = compile_block
    c_open += a_open
    c_close += a_open
    body = src[c_open+1:c_close]
    if not re.search(r"(isCoreLibraryDesugaringEnabled|coreLibraryDesugaringEnabled)", body):
        setting = "\\n        isCoreLibraryDesugaringEnabled = true\\n    " if kts else "\\n        coreLibraryDesugaringEnabled true\\n    "
        src = src[:c_close] + setting + src[c_close:]
else:
    block = (
        "\\n    compileOptions {\\n"
        "        sourceCompatibility = JavaVersion.VERSION_17\\n"
        "        targetCompatibility = JavaVersion.VERSION_17\\n"
        "        isCoreLibraryDesugaringEnabled = true\\n"
        "    }\\n"
        if kts else
        "\\n    compileOptions {\\n"
        "        sourceCompatibility JavaVersion.VERSION_17\\n"
        "        targetCompatibility JavaVersion.VERSION_17\\n"
        "        coreLibraryDesugaringEnabled true\\n"
        "    }\\n"
    )
    src = src[:a_close] + block + src[a_close:]

dependency = "com.android.tools:desugar_jdk_libs:2.1.4"
if dependency not in src:
    declaration = (
        f'\\ndependencies {{\\n    coreLibraryDesugaring("{dependency}")\\n}}\\n'
        if kts else
        f"\\ndependencies {{\\n    coreLibraryDesugaring '{dependency}'\\n}}\\n"
    )
    src += declaration

gradle.write_text(src, encoding="utf-8")
print(f"Configured core library desugaring in {gradle}")
