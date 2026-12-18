# Run from the repository root. All guest interaction uses the QEMU monitor.
packer {
  required_version = ">= 1.10.0"
}

source "null" "zealos" {
  communicator = "none"
}

build {
  sources = ["source.null.zealos"]

  provisioner "shell-local" {
    inline = ["python3 tools/appliance.py install"]
  }

  post-processors {
    post-processor "shell-local" {
      inline = ["python3 tools/appliance.py validate"]
    }
    post-processor "artifice" {
      files = ["zealous-build/dist/*.xva", "zealous-build/dist/NOTICES.txt", "zealous-build/dist/BUILD.json", "zealous-build/dist/SHA256SUMS"]
    }
  }
}
