#!/usr/bin/env bash
# Live proof that the endpoints of the easy example's preset are there, that the services' normal names
# lead to them, and that their security group is closed to everything but the VPC. The self-test runs it
# once the example is applied, signed in as the identity that applied it. It needs terraform, aws, getent
# and jq, and no instance in the VPC.
#
#   private_dns_live.sh <the easy example's directory>
#
# It proves, by reading what AWS has:
#
#   1. the preset made the endpoints of session-manager, which are ssm and ssmmessages, and no others;
#   2. each is available, with private DNS on and the example's security group and no other on it;
#   3. that group has one rule in, TCP 443 from the VPC's range, and none out, so nothing outside the
#      VPC gets in;
#   4. the VPC has DNS resolution and DNS hostnames on, and a private hosted zone with the service's
#      normal name is associated with it, which is what answers that name inside the VPC;
#   5. the endpoint's own name resolves to the addresses of its network interfaces in the subnet.
#
# It does not prove these, which take something that runs inside the VPC:
#
#   - what the VPC's resolver answers for the normal name. Nothing here asks it: 4 shows that the zone is
#     in place, and 5 the addresses behind the endpoint, which are read under its other name;
#   - that a request gets through an endpoint, or that its policy refuses another account's credentials.
#
# Exit: 0 when all of 1 to 5 holds, 1 when something does not. No account id, identity or credential is
# printed.
set -euo pipefail

easy="$(cd "${1:?Give the directory of the easy example.}" && pwd)"

for tool in aws getent jq terraform; do
  command -v "$tool" >/dev/null || {
    echo "$tool is not installed." >&2
    exit 1
  }
done

: "${AWS_REGION:?Set AWS_REGION to the Region of the example.}"
export AWS_PAGER=""

# How often, and how many seconds apart, it asks again for a name that is not there yet.
tries="${PROOF_TRIES:-24}"
pause="${PROOF_PAUSE:-5}"

failed=0
redact() { sed -E 's/[0-9]{12}/<account id>/g' | tr '\n' ' ' | cut -c1-400; }
proved() { printf 'PROVED: %s\n' "$*"; }
wrong() {
  printf 'WRONG:  %s\n' "$*" >&2
  failed=$((failed + 1))
}

errors="$(mktemp)"
trap 'rm -f "$errors"' EXIT

# ask <aws arguments>: prints the answer as JSON. A call that fails ends the proof.
ask() {
  aws "$@" --output json 2>"$errors" || {
    printf 'WRONG:  aws %s %s failed: %s\n' "$1" "$2" "$(redact <"$errors")" >&2
    return 1
  }
}

# expect <what is proved> <what it should be> <what it is>
expect() {
  if [[ "$2" == "$3" ]]; then
    proved "$1."
  else
    wrong "$1: expected ${2:-nothing}, found $(redact <<<"${3:-nothing}")"
  fi
}

# addresses <name>: its IPv4 addresses, sorted, with commas between them.
addresses() { { getent ahostsv4 "$1" || true; } | awk '{ print $1 }' | sort -u | paste -sd, -; }

ids="$(terraform -chdir="$easy" output -json ids)"
group_id="$(terraform -chdir="$easy" output -json security_group_ids | jq -r 'if length == 1 then .[] else empty end')"
if [[ ! "$group_id" =~ ^sg- ]]; then
  wrong "the example's security_group_ids output should have one group."
  exit 1
fi

# --- 1. The endpoints of the preset ---------------------------------------------------------------

expect "the preset made the endpoints of session-manager and no others" \
  "workloads/ssm,workloads/ssmmessages" "$(jq -r 'keys | join(",")' <<<"$ids")"

# --- 2. Each endpoint -----------------------------------------------------------------------------

mapfile -t endpoint_ids < <(jq -r '.[]' <<<"$ids")
endpoints="$(ask ec2 describe-vpc-endpoints --vpc-endpoint-ids "${endpoint_ids[@]}")"
mapfile -t vpc_ids < <(jq -r '[.VpcEndpoints[].VpcId] | unique[]' <<<"$endpoints")
if ((${#vpc_ids[@]} != 1)); then
  wrong "the endpoints should be in one VPC, and are in ${#vpc_ids[@]}."
  exit 1
fi
vpc_id="${vpc_ids[0]}"

endpoint() { jq -c --arg id "$(jq -r --arg name "$1" '.[$name]' <<<"$ids")" '.VpcEndpoints[] | select(.VpcEndpointId == $id)' <<<"$endpoints"; }

mapfile -t names < <(jq -r 'keys[]' <<<"$ids")
for name in "${names[@]}"; do
  expect "$name is available, with private DNS on and the example's security group only" \
    "available true $group_id" \
    "$(endpoint "$name" | jq -r '[.State, (.PrivateDnsEnabled | tostring), ([.Groups[].GroupId] | sort | join(","))] | join(" ")')"
done

# --- 3. The rules of the group --------------------------------------------------------------------

range="$(ask ec2 describe-vpcs --vpc-ids "$vpc_id" | jq -r '.Vpcs[0].CidrBlock')"
rules="$(ask ec2 describe-security-group-rules --filters "Name=group-id,Values=$group_id")"

# The source is whichever of the four kinds the rule has, so a rule from a group or a list shows too.
shown='"\(.IpProtocol) \(.FromPort) \(.ToPort) \(.CidrIpv4 // .CidrIpv6 // .PrefixListId // .ReferencedGroupInfo.GroupId)"'
expect "the group has one rule in, TCP 443 from the VPC's range $range, and so none from 0.0.0.0/0" \
  "tcp 443 443 $range" "$(jq -r "[.SecurityGroupRules[] | select(.IsEgress | not) | $shown] | join(\", \")" <<<"$rules")"
expect "the group has no rule out" \
  "" "$(jq -r "[.SecurityGroupRules[] | select(.IsEgress) | $shown] | join(\", \")" <<<"$rules")"

# --- 4. The normal name ---------------------------------------------------------------------------

support="$(ask ec2 describe-vpc-attribute --vpc-id "$vpc_id" --attribute enableDnsSupport | jq -r '.EnableDnsSupport.Value')"
hostnames="$(ask ec2 describe-vpc-attribute --vpc-id "$vpc_id" --attribute enableDnsHostnames | jq -r '.EnableDnsHostnames.Value')"
expect "the VPC has DNS resolution and DNS hostnames on" "true true" "$support $hostnames"

zones="$(ask route53 list-hosted-zones-by-vpc --vpc-id "$vpc_id" --vpc-region "$AWS_REGION")"
for name in "${names[@]}"; do
  # ssm and ssmmessages are both <service>.<region>.amazonaws.com.
  normal_name="${name#*/}.$AWS_REGION.amazonaws.com"
  expect "$normal_name is one of the DNS names of $name" \
    "1" "$(endpoint "$name" | jq -r --arg name "$normal_name" '[.DnsEntries[] | select(.DnsName == $name)] | length')"
  expect "a private hosted zone for $normal_name is associated with the VPC" \
    "1" "$(jq -r --arg name "$normal_name." '[.HostedZoneSummaries[] | select(.Name == $name)] | length' <<<"$zones")"
done

# --- 5. The addresses -----------------------------------------------------------------------------

for name in "${names[@]}"; do
  mapfile -t interface_ids < <(endpoint "$name" | jq -r '.NetworkInterfaceIds[]')
  interfaces="$(ask ec2 describe-network-interfaces --network-interface-ids "${interface_ids[@]}")"
  private="$(jq -r '.NetworkInterfaces[].PrivateIpAddress' <<<"$interfaces" | sort -u | paste -sd, -)"

  # The regional name of the endpoint is a public record with its private addresses in it.
  # https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html#interface-endpoint-dns-resolution
  own_name="$(endpoint "$name" | jq -r '[.DnsEntries[].DnsName | select(endswith(".vpce.amazonaws.com"))][0] // empty')"
  found=""
  for _ in $(seq "$tries"); do
    found="$(addresses "$own_name")"
    [[ "$found" != "$private" ]] || break
    sleep "$pause"
  done
  expect "$own_name resolves to $private, the network interfaces of $name in the subnet" "$private" "$found"
done

# --------------------------------------------------------------------------------------------------

if ((failed > 0)); then
  echo "$failed of the checks did not hold." >&2
  exit 1
fi
echo "All of it holds. Nothing here asked the VPC's resolver or sent a request through an endpoint."
