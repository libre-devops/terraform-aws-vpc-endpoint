<!--
  Header for the minimal example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Minimal example

**Billed while it exists:** the endpoint is charged
[by the hour for each subnet it is in](https://aws.amazon.com/privatelink/pricing/), which is one here.
Nothing else in it is.

The smallest useful call to this module: one interface endpoint, for Systems Manager, in one private
subnet. The VPC and the security group are there to put it in and to let HTTPS reach it. The environment
comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e minimal`, which applies the stack then always destroys it.

The plan warns that the endpoint has one subnet, which one of your own should not, and that the VPC has no
flow log, which a test VPC can do without.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
