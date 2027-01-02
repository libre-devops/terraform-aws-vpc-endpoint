<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AWS VPC Endpoint

VPC endpoints: the private way to an AWS service, on its normal name, for this account's credentials only. One by name, or all that a workload needs as one entry.

[![CI](https://github.com/libre-devops/terraform-aws-vpc-endpoint/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-aws-vpc-endpoint/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-aws-vpc-endpoint?sort=semver&label=release)](https://github.com/libre-devops/terraform-aws-vpc-endpoint/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-aws-vpc-endpoint)](./LICENSE)

---

## Overview

An interface endpoint is a network interface in your own subnet that leads to an AWS service through
[AWS PrivateLink](https://docs.aws.amazon.com/vpc/latest/privatelink/what-is-privatelink.html), so a
subnet with no way out can still call the service. The key of the `vpc_endpoints` map is the endpoint's
name, which becomes its `Name` tag. Each endpoint takes its `vpc_id` and one service. An entry of
[`presets`](#presets) is every endpoint that a workload with no way to the internet needs.

| Setting | Default | Why |
|---------|---------|-----|
| `vpc_endpoint_type` | `Interface` | The type AWS services are reached by. Only S3 and DynamoDB have a gateway as well. |
| `private_dns_enabled` | true for an interface endpoint to an AWS service | The service's normal name answers with the endpoint's private addresses, so nothing in your code changes. |
| `policy_scope` | `account` | Only this account's credentials get through, so the endpoint is no way out for data with somebody else's keys. |
| `security_group_ids` | required for an interface endpoint | Without one AWS attaches [the VPC's default security group](https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html), which [terraform-aws-vpc](https://github.com/libre-devops/terraform-aws-vpc) empties, and nothing gets an answer. |
| `ip_address_type`, `dns_options` | left to AWS | They follow the service and the subnets. |

Each default can be changed for an endpoint. The module warns at plan when one lets everybody's
credentials through, has one subnet only, or has private DNS off for an AWS service.

The outputs are maps keyed by endpoint name: `ids`, `arns`, `states`, `service_names`, `dns_names` (the
regional name), `dns_entries` (every name), `network_interface_ids`, `prefix_list_ids` and `policies`.
`vpc_endpoints` holds the full resources. `preset_endpoint_counts` is keyed by preset.

### Presets

`presets` is a map by a label of your own. An entry takes `vpc_id`, `subnet_ids`, one list of
`security_group_ids` for the whole set, and `services`, which is a list of these names:

| Name | Endpoints | For |
|------|-----------|-----|
| `session-manager` | [`ssm`, `ssmmessages`](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html) | An instance that Session Manager reaches. |
| `ecs-fargate` | [`ecr.api`, `ecr.dkr`, the gateway endpoint for `s3`](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html) and [`logs`](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/vpc-endpoints.html) | A Fargate task that pulls its image from Amazon ECR and writes its log. |
| `ecs-exec` | [`ssmmessages`](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ecs-exec.html) | A command in a running container. |
| `secrets-manager` | [`secretsmanager`](https://docs.aws.amazon.com/secretsmanager/latest/userguide/vpc-endpoint-overview.html) | Secrets. |
| `ssm-parameters` | [`ssm`](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html) | Parameter Store. |
| `kms` | [`kms`](https://docs.aws.amazon.com/kms/latest/developerguide/vpce-create-endpoint.html) | Keys of your own, also for encrypted parameters, sessions and ECS Exec. |
| `sts` | [`sts`](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sts_vpc_endpoint_create.html) | Assuming a role, through the Regional address of STS. |
| `lambda-invoke` | [`lambda`](https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc-endpoints.html) | Invoking functions. |
| `cloudwatch-logs` | [`logs`](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/cloudwatch-logs-and-interface-VPC.html) | Writing logs. |

A service that two of them need is made once. An endpoint of a preset is named `<label>/<service>`, such as
`workloads/ecr.api`, in its `Name` tag and in every output. The defaults are those of a single endpoint.
For any other service or setting, add an entry to `vpc_endpoints` beside it.

- **The endpoint for `s3`** is a gateway endpoint, so it works through route tables: give the ones of the
  subnets in `route_table_ids`. They [come from a module of their own](#gateway-endpoints). A route table takes
  [one route to Amazon S3](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html), so
  for a VPC that has an endpoint for it already, set `create_gateway_endpoints = false` instead.
- **Image layers** come from [a bucket of Amazon ECR's own](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html#ecr-minimum-s3-perms),
  through an address that [ECR signs](https://github.com/aws-samples/data-perimeter-policy-examples/blob/main/service_owned_resources.md),
  so neither `account` nor `organization` covers them. The policy of this endpoint has a statement for that
  bucket as well. A policy of your own needs one too, in `policies = { s3 = ... }` or on the endpoint the VPC
  has already.
- **The first pull of an image that a pull through cache rule fetches** [needs a way to the internet](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html),
  and so does an image from another registry.
- **SSM Agent older than 3.3.40.0** needs [`ec2messages`](https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-setting-up-messageAPIs.html)
  too, in a Region launched before 2024.

### Naming the service

| Input | What it is |
|-------|------------|
| `service` | The short name of an AWS service, such as `ssm`, `logs`, `kms` or `ecr.dkr`. The module writes `com.amazonaws.<region>.<service>`. |
| `service_name` | The full name: another provider's endpoint service, or an AWS service whose name has another shape, such as `aws.sagemaker.<region>.notebook`. |
| `resource_configuration_arn` | For the types `Resource` and `Tunnel`. |
| `service_network_arn` | For the type `ServiceNetwork`. |

[The list of services](https://docs.aws.amazon.com/vpc/latest/privatelink/aws-services-privatelink-support.html)
has their names. `service_region` reaches
[some of them in another Region](https://docs.aws.amazon.com/vpc/latest/privatelink/aws-services-cross-region-privatelink-support.html).

### Private DNS

AWS keeps [a hidden private hosted zone](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html)
for the endpoint, so `ssm.eu-west-2.amazonaws.com` answers with its private addresses inside the VPC. The
VPC needs [DNS resolution and DNS hostnames](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html)
on, as it has in terraform-aws-vpc. Two services need a setting for an interface endpoint:

- `dynamodb` [has no private DNS](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/privatelink-interface-endpoints.html):
  set `private_dns_enabled = false` and use the endpoint's own name, which is in `dns_names`.
- `s3` with private DNS [needs a gateway endpoint for S3 in the VPC](https://docs.aws.amazon.com/AmazonS3/latest/userguide/privatelink-interface-endpoints.html),
  which takes the traffic from inside it. Without one, set
  `dns_options = { private_dns_only_for_inbound_resolver_endpoint = false }`.

### The endpoint policy

[An endpoint policy](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-access.html) says who
may use the endpoint and for what. It grants nothing: the caller still needs its IAM permissions. The one
AWS gives an endpoint by itself lets everything through. `policy_scope` picks another:

| `policy_scope` | Who gets through |
|----------------|------------------|
| `account` | Principals of this account ([`aws:PrincipalAccount`](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_condition-keys.html#condition-keys-principalaccount)). |
| `organization` | Principals of every account in the organisation in `organization_id` ([`aws:PrincipalOrgID`](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_condition-keys.html#condition-keys-principalorgid)). |
| `full_access` | Everybody. It is sent in full, because leaving the policy out would change nothing on an endpoint that already has one. |

The `account` scope also refuses these, which may have worked before the endpoint was there:

- A role in another account, even when it was assumed from inside the VPC. `organization` lets it in when
  that account is in the organisation.
- Unsigned requests, such as an anonymous read of a public bucket, or
  [`AssumeRoleWithWebIdentity`](https://docs.aws.amazon.com/STS/latest/APIReference/API_AssumeRoleWithWebIdentity.html),
  which IAM roles for service accounts on Amazon EKS use. `organization` refuses them too, so the `sts`
  endpoint of such a cluster needs [a `policy` of its own](https://github.com/aws-samples/data-perimeter-policy-examples/blob/main/vpc_endpoint_policies/sts_endpoint_policy.json).

Neither scope limits what those principals reach: they can still write to a bucket in any account that
lets them. That takes [`aws:ResourceAccount` or `aws:ResourceOrgID`](https://docs.aws.amazon.com/IAM/latest/UserGuide/access_policies_data-perimeters.html)
in a `policy` of your own, which wins over the scope, with an exception for
[what AWS itself owns](https://github.com/aws-samples/data-perimeter-policy-examples/blob/main/service_owned_resources.md),
such as the public documents of Systems Manager. [`examples/complete`](./examples/complete) has one.

### Services without a policy

Some services take no endpoint policy, and then
[everything gets through](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-access.html). The
module asks AWS for each endpoint, sends a policy only where it is taken, and warns when one you wrote is
not. `policies` has null for an endpoint without one.

The lookup needs `ec2:DescribeVpcEndpointServices`. A service that does not exist fails the plan there, with
`reading EC2 VPC Endpoint Services: couldn't find resource` and the endpoint's name in the address. It asks
the provider's Region, so `policy_supported = true` or `false` answers instead when `region` is another one
and the service is not in both, and in AWS GovCloud (US), where the lookup returns names only.

### Subnets and security groups

An endpoint has one network interface in each subnet, and takes
[one subnet for each Availability Zone](https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html).
Two zones keep it going when one is lost.

The security group is a resource of its own, made with
[terraform-aws-security-group](https://github.com/libre-devops/terraform-aws-security-group) and given by id.
It has to let in TCP 443 from whatever calls the service, which is the range of the VPC or, narrower, the
security group of the workload. It needs no rule out:
[a service opens no connection through its endpoint](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html),
and [the answer to a request that was let in is let out](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html).

The caller's own group has to let TCP 443 out to the endpoints, and for a gateway endpoint to
[the prefix list of the service](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-s3.html).
`prefix_list_ids` has its id. [`examples/complete`](./examples/complete) has the groups of both sides.

`subnet_configuration` in place of `subnet_ids` gives the endpoint an address of your own in each subnet.
Changing one [replaces the network interface](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_SubnetConfiguration.html),
which cuts that subnet off for a moment.

### Gateway endpoints

`vpc_endpoint_type = "Gateway"` with `route_table_ids` is for S3 and DynamoDB. Leaving `route_table_ids` out
leaves the endpoint's route tables alone, and `[]` takes them all off.

The endpoint writes its route into each of them. A route table is made with
[terraform-aws-route-table](https://github.com/libre-devops/terraform-aws-route-table), and its
`subnet_associations` puts the subnets on it, as in [`examples/complete`](./examples/complete). Do not give the
endpoint the main route table of the VPC: terraform-aws-vpc keeps that one empty, for the subnets that are to
reach nothing.

### Quotas and cost

An interface endpoint is [billed by the hour in each Availability Zone, and for each GB](https://aws.amazon.com/privatelink/pricing/)
that goes through it, from the moment it exists. A started hour counts as a whole one.
[Gateway endpoints](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html) have no charge.

The price in Europe (London) was $0.011 an hour for each endpoint in each zone in December 2026, and $0.01 for
each GB. In one zone, and for a month of 730 hours:

| Preset | Interface endpoints | An hour | A month |
|--------|---------------------|---------|---------|
| `session-manager` | 2 | $0.022 | $16.06 |
| `ecs-fargate` | 3 | $0.033 | $24.09 |
| Each of the others | 1 | $0.011 | $8.03 |

A second zone doubles it. `preset_endpoint_counts` has the numbers for each entry: `interface`, `gateway`, and
`billed`, which is the interface endpoints times the subnets.

The [default quotas](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-limits-endpoints.html) are 50
interface and Gateway Load Balancer endpoints in a VPC, counted together, and 20 gateway endpoints in a
Region. Both can be raised.

### Not in this module

- The VPC, its route tables and the security groups: [terraform-aws-vpc](https://github.com/libre-devops/terraform-aws-vpc),
  [terraform-aws-route-table](https://github.com/libre-devops/terraform-aws-route-table) and
  [terraform-aws-security-group](https://github.com/libre-devops/terraform-aws-security-group).
- An endpoint service of your own, and accepting connections to it.
- Notifications about the state of an endpoint.

## Azure equivalent

| Azure | AWS | Notes |
|-------|-----|-------|
| Private endpoint | Interface endpoint (AWS PrivateLink) | An Azure private endpoint leads to [one resource](https://learn.microsoft.com/azure/private-link/private-link-overview), and an interface endpoint to a whole service in a Region. |
| Private DNS zone (`privatelink.*`) and its zone group | Private DNS on the endpoint | `private_dns_enabled`. AWS keeps the zone. |
| Service endpoint and service endpoint policy | Gateway endpoint and its policy | Amazon S3 and DynamoDB only. |
| Private Link service | Endpoint service | Not in this module. |
| Network security group, with network policies on for the private endpoint subnet | Security groups on the endpoint's network interfaces | `security_group_ids`. The group is a resource of its own in both: [terraform-aws-security-group](https://github.com/libre-devops/terraform-aws-security-group). |
| None | Endpoint policy | Azure has no policy on a private endpoint. |

Libre DevOps Azure module: [terraform-azurerm-private-endpoint](https://github.com/libre-devops/terraform-azurerm-private-endpoint).

## Usage

What a workload needs with no way to the internet, as one entry:

```hcl
module "vpc_endpoint" {
  source  = "libre-devops/vpc-endpoint/aws"
  version = "~> 6.1"

  tags = module.tags.tags

  presets = {
    workloads = {
      vpc_id             = module.vpc.ids[local.vpc_name]
      subnet_ids         = module.vpc.subnet_ids_by_vpc[local.vpc_name]
      security_group_ids = [module.security_group.ids[local.group_name]]
      services           = ["session-manager", "secrets-manager"]
    }
  }
}
```

Single endpoints, in the same call or in one of their own:

```hcl
  vpc_endpoints = {
    for service in ["sqs", "sns"] : "vpce-ldo-euw2-prd-${service}" => {
      vpc_id             = module.vpc.ids[local.vpc_name]
      service            = service
      subnet_ids         = module.vpc.subnet_ids_by_vpc[local.vpc_name]
      security_group_ids = [module.security_group.ids[local.group_name]]
    }
  }
```

`module.vpc_endpoint.ids["workloads/ssm"]` is what `aws:SourceVpce` takes in a resource's policy.

## Examples

- [`examples/easy`](./examples/easy) - what Session Manager needs in a VPC with no way out, as one preset.
- [`examples/minimal`](./examples/minimal) - one endpoint in one subnet.
- [`examples/complete`](./examples/complete) - single endpoints with settings of their own, one with its own
  policy, beside a preset for Fargate tasks whose endpoints only the tasks reach, in two zones.

They are billed by the hour for each interface endpoint in each subnet while they exist.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the endpoints this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block an endpoint comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `interface_endpoint_has_security_groups` | `aws_vpc_endpoint` | Set `security_group_ids`. It finds an endpoint whose groups are taken off, not one made without any: AWS has given that one the VPC's default group by the time its groups are known. |
| `interface_endpoint_has_private_dns` | `aws_vpc_endpoint` | Set `private_dns_enabled` to true, for an AWS service. |
| `vpc_endpoint_has_a_name` | `aws_vpc_endpoint` | Set a `Name` tag: an endpoint has no other name than its id. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-aws` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy
recipes mirror the action; `just e2e` applies an example then always destroys it, defaulting to
`easy`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Both the file and this table are reviewed
in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
