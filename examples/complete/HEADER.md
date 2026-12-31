<!--
  Header for the complete example README. Edit this file, then run `just docs`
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

# Complete example

**Billed while it exists:** each endpoint is charged
[by the hour for each subnet it is in](https://aws.amazon.com/privatelink/pricing/), which is three
endpoints in two subnets here. Nothing else in it is.

What Session Manager needs to reach an instance in a VPC with no internet gateway and no NAT gateway. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

| Endpoint | Needed for |
|----------|------------|
| `ssm` | The Systems Manager API. |
| `ssmmessages` | The channel a session runs through. |
| `ec2messages` | [SSM Agent older than 3.3.40.0](https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-setting-up-messageAPIs.html). Newer ones use `ssmmessages`. Regions launched since 2024 do not have it. |

Some options of Session Manager take [more endpoints](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html):
`kms` for sessions encrypted with AWS KMS, and `logs` or `s3` for session logs.

The `ssm` endpoint has a policy of its own. This account's identities reach this account's resources, and
of the rest only the documents and parameters that AWS publishes. The other two have the module's default,
which lets this account's identities through.

The plan warns that the VPC has no flow log, which a test VPC can do without.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
