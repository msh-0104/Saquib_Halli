"""
Capstone Project Build Script
Automates schema initialization, test execution, and packaging/artifact generation.
"""

import os
import shutil
import subprocess
import sys
from pathlib import Path

def run_step(name, command):
    print(f"\n[BUILD] Step: {name}...")
    result = subprocess.run(command, shell=True)
    if result.returncode != 0:
        print(f"[ERROR] Build failed during: {name}")
        sys.exit(result.returncode)
    print(f"[SUCCESS] {name} completed.")

def main():
    print("==========================================")
    print(" Starting Brownfield Todo App Build Process")
    print("==========================================")

    # 1. Clean previous build artifacts
    dist_dir = Path("dist")
    if dist_dir.exists():
        shutil.rmtree(dist_dir)
    print("[SUCCESS] Cleaned old build artifacts.")

    # 2. Initialize / Verify SQLite Database
    db_path = "todo.db"
    if Path(db_path).exists():
        os.remove(db_path)
    run_step("Database Schema Initialization", f"{sys.executable} -c \"from src.database import Database; db = Database(); db.init_schema()\"")

    # 3. Run Automated Unit Tests (Quality Gate)
    run_step("Automated Unit Test Suite", f"{sys.executable} -m pytest -v")

    # 4. Generate Deployable Artifact (Python wheel / sdist package)
    run_step("Generate Deployable Artifact", f"{sys.executable} -m pip install --upgrade build && {sys.executable} -m build")

    print("\n==========================================")
    print(" Build & Packaging Completed Successfully!")
    print(" Deployable artifacts located in /dist")
    print("==========================================")

if __name__ == "__main__":
    main()