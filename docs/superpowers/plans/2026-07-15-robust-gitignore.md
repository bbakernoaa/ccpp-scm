# Robust .gitignore Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the current basic `.gitignore` with a highly robust, comprehensive, and well-categorized version supporting Fortran, Python, C++, standard IDEs, and OS-specific files while preserving existing project-specific ignores.

**Architecture:** Use a single structured `.gitignore` at the root directory divided into logical, commented sections.

**Tech Stack:** Git version control, standard glob syntax.

## Global Constraints
- **Preservation:** All existing custom ignores (such as CCPP physics files, `scm/bin/*`, and `scm/data/`) must be retained exactly.
- **Safety:** Do not stage or commit files during the implementation phase. Only make the surgical file modification.

---

### Task 1: Update .gitignore File

**Files:**
- Modify: `.gitignore`

**Interfaces:**
- Consumes: None
- Produces: Robust git ignore patterns across the repository

- [ ] **Step 1: Write the updated .gitignore content**

Replace the entire content of `.gitignore` with the following comprehensive, categorized structure:

```gitignore
# ==============================================================================
# SCM / CCPP Project-Specific Ignores
# ==============================================================================
# SCM binary executables & metadata
scm/bin/*
.metadata
non-tracked_files/

# Documentation builds
scm/doc/_build/
scm/doc/html/
scm/doc/latex/

# Specific data files and folders
scm/data/
scm/data/physics_input_data/qr_acr*.dat
scm/data/physics_input_data/freezeH2O.dat
scm/data/physics_input_data/CCN_ACTIVATE.BIN
scm/data/physics_input_data/cam5_4_143_NAAI_monclimo2.nc
scm/data/physics_input_data/cam5_4_143_NPCCN_monclimo2.nc

# ==============================================================================
# Fortran & C++ Compilation Products
# ==============================================================================
# Object files, static/dynamic libraries
*.[oa]
*.obj
*.so
*.dylib
*.dll
*.lib

# Fortran module files
*.mod
*.smod
*.sub

# Debugging and compilation databases
*.d
*.dSYM/
compile_commands.json

# ==============================================================================
# Python Tooling & Environments
# ==============================================================================
# Byte-compiled / optimized / DLL files
__pycache__/
*.pyc
*.pyo
*.pyd

# Python virtual environments & packages
.venv/
venv/
env/
ENV/
*.egg-info/
.eggs/
dist/
eggs/
lib/
lib64/
parts/
sdist/
var/

# Python quality/testing tools
.pytest_cache/
.ruff_cache/
.mypy_cache/
.tox/
.coverage
htmlcov/

# ==============================================================================
# CMake & General Build Systems
# ==============================================================================
# CMake build directories (various naming patterns)
build*/
cmake-build-*/
.cmake/
CMakeCache.txt
CMakeFiles/

# ==============================================================================
# IDEs, Editors, & OS Artifacts
# ==============================================================================
# VS Code
.vscode/

# JetBrains (CLion, PyCharm, etc.)
.idea/

# Editors (Vim, Emacs, etc.)
*~
*.swp
*.swo
\#*\#
.\#*

# macOS System Files
.DS_Store
.AppleDouble
.LSOverride

# Windows System Files
Thumbs.db
ehthumbs.db
```

- [ ] **Step 2: Run test to verify the ignores work**

Run the following shell commands to check that local build directories and caches are correctly marked as ignored, and compile_commands.json or IDE files would be ignored.

Run: `git status --ignored`

Expected output:
`build_cpp_real/` and other directories match as ignored, and no unexpected untracked files are introduced.

Run a check using `git check-ignore` on a set of hypothetical files to verify:
`git check-ignore -v build_compiler/test.o .venv/lib/ __pycache__/test.pyc .vscode/settings.json .idea/workspace.xml test.mod`

Expected output:
Each file is mapped to a rule in `.gitignore`. For example, `build_compiler/test.o` matches `build*/` or `*.[oa]`.

- [ ] **Step 3: Commit the changes**

Do not stage or commit unless instructed, but the command to stage the file is:
`git add .gitignore`
