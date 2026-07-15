# Design Specification: Robust .gitignore for SCM CCPP Meta Project
Date: 2026-07-15
Status: Approved

## 1. Overview
The SCM (Single Column Model) CCPP (Common Community Physics Package) meta project is a multi-language (Fortran, Python, C++) codebase. This design specification outlines the structure and contents of a robust and comprehensive `.gitignore` file that caters to all these ecosystems, while fully preserving the project-specific custom ignore rules.

## 2. Requirements & Goals
- **Multi-language Support:** Explicitly ignore compiled artifacts, caches, and tooling files for Fortran, Python, and C++/CMake.
- **IDE/Editor Support:** Support standard configuration files for VS Code, JetBrains (CLion, PyCharm), Vim, Emacs, and other common editors to avoid committing developer-specific environment state.
- **OS Compatibility:** Ignore platform-specific system metadata for macOS (e.g., `.DS_Store`) and Windows.
- **Zero Loss of Project-Specific Custom Rules:** Retain existing custom rules for CCPP metadata, SCM binary structures, local document builds, and specific atmospheric data directories (e.g., `scm/data/`).

## 3. Detailed Rules Structure
The `.gitignore` file will be organized into five clearly categorized, self-documenting sections:

### Section 1: SCM / CCPP Project-Specific Ignores
Retains all existing ignores:
- `scm/bin/*` for compiled model executables.
- `.metadata` and `non-tracked_files/` for internal tooling.
- `scm/doc/_build/`, `scm/doc/html/`, and `scm/doc/latex/` for local Sphinx documentation builds.
- `scm/data/` for local physics and raw inputs, along with specific files such as `qr_acr*.dat`, `freezeH2O.dat`, and `CCN_ACTIVATE.BIN`.

### Section 2: Fortran & C++ Compilation Products
- Object files (`*.o`, `*.obj`) and dynamic/static libraries (`*.so`, `*.dylib`, `*.dll`, `*.lib`, `*.a`).
- Fortran module intermediate files (`*.mod`, `*.smod`, `*.sub`).
- Compilation databases (`compile_commands.json`) and debug output (`*.dSYM/`).

### Section 3: Python Tooling & Environments
- Byte-compiled/optimized files (`__pycache__/`, `*.pyc`, `*.pyo`, `*.pyd`).
- Virtual environments (`.venv/`, `venv/`, `env/`, `ENV/`).
- Python build/distribution leftovers (`*.egg-info/`, `dist/`, `build/`).
- Python quality/testing tools caches (`.pytest_cache/`, `.ruff_cache/`, `.mypy_cache/`, `.coverage`, `htmlcov/`).

### Section 4: CMake & General Build Systems
- Diverse cmake build structures (`build*/`, `cmake-build-*/`, `.cmake/`).
- Standard CMake temporary files (`CMakeCache.txt`, `CMakeFiles/`).

### Section 5: IDEs, Editors, & OS Artifacts
- VS Code configuration folders (`.vscode/`).
- JetBrains metadata (`.idea/`).
- Editor backups and swap files (`*~`, `*.swp`, `*.swo`, `\#*\#`).
- macOS metadata (`.DS_Store`, `.AppleDouble`, `.LSOverride`).
- Windows metadata (`Thumbs.db`).

## 4. Verification Plan
- Inspect `.gitignore` syntax compatibility.
- Run `git status --ignored` to verify that compiled artifacts and local build directories are correctly matched.
