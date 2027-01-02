<!--
  Header for the easy example README. Edit this file, then run `just docs`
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

# Easy example

**Billed while it exists:** each endpoint is charged
[by the hour for each subnet it is in](https://aws.amazon.com/privatelink/pricing/), which is two
endpoints in one subnet here. Nothing else in it is.

`services = ["session-manager"]` is every endpoint that Session Manager needs to reach an instance in a VPC
with no internet gateway and no NAT gateway: `ssm` and `ssmmessages`. The security group is one block, with
one rule in and none out. An instance in the subnet needs
[a role that Systems Manager accepts](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-instance-permissions.html),
and a security group that lets HTTPS out to the VPC.

The environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e easy`, which applies the stack then always destroys it.

For a container as well, add `"ecs-fargate"` to `services` and a route table for its S3 endpoint, as
[`examples/complete`](../complete) does. The subnet here is on the main route table of the VPC, which is empty.

The plan warns that the endpoints have one subnet, which is enough for a test VPC.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
