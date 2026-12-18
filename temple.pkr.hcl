# Run from the repository root. All guest interaction uses the QEMU monitor.
packer {
  required_version = ">= 1.10.0"
}

variable "excommunicate" {
  type        = bool
  default     = false
  description = "Remove the staged raw disk and ISO after validation passes"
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
      inline = [var.excommunicate ? "python3 tools/appliance.py validate --excommunicate" : "python3 tools/appliance.py validate"]
    }
    post-processor "artifice" {
      files = ["xva-ngelical-build/dist/*.xva", "xva-ngelical-build/dist/NOTICES.txt", "xva-ngelical-build/dist/BUILD.json", "xva-ngelical-build/dist/SHA256SUMS"]
    }
  }
}
