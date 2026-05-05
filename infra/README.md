# Infrastructure

AWS deployment for the Cops & Robbers Godot dedicated server.

## Topology

- One always-on **lobby** ECS service (Service = 1 task, behind NLB on UDP 24565).
- Per-game ECS tasks launched on demand by the lobby's Rust **sidecar** via `ecs:RunTask`. Each game task gets its own UDP NLB listener on a port from the 40000–40099 range.
- Game tasks self-terminate when the match ends (after a 60s replay window) and tear down their listener + target group.
- Final game state + move log are uploaded to S3 (`<stack>-replays-<account>-<region>`) before the game task exits. The lobby fetches replays from S3 on demand.

```
client → NLB:24565 (lobby listener) → lobby task
             :40000-40099 (per-game listeners) → game task
                                                   ↓ on finish
                                                  S3 replays bucket
```

Reference implementation: [`/home/matt/projects/dogwars`](../../dogwars) — the architecture is a direct port.

## Files

| Path | Purpose |
| --- | --- |
| `Dockerfile` | Godot headless server image (ARM64, Godot 4.4). |
| `sidecar/` | Rust orchestrator (axum + AWS SDK). Runs alongside Godot in both task types. |
| `cloudformation.yaml` | Single-template IaC: cluster, ASG, NLB, task defs, lobby service, IAM, replay bucket. |
| `infra/deploy-role.cfn.yaml` | One-time IAM role + GitHub OIDC trust used by the deploy workflow. Apply manually. |
| `.github/workflows/deploy-stack.yml` | Build & push images, then `aws cloudformation deploy`. |
| `.github/workflows/desktop-build.yml` | Build Windows + Linux + macOS client binaries and attach them to the GitHub Release. |

## One-time AWS bootstrap

The stack assumes two ECR repositories exist:

```sh
aws ecr create-repository --repository-name car --region us-east-1
aws ecr create-repository --repository-name car-sidecar --region us-east-1
```

GitHub Actions authenticates to AWS via OIDC against a `car-dev-deploy-role`
created by `infra/deploy-role.cfn.yaml`. Apply that template once before the
first deploy:

```sh
# Skip OidcProviderArn if no GitHub OIDC provider exists in the account yet.
aws cloudformation deploy \
  --stack-name car-dev-deploy-role \
  --template-file infra/deploy-role.cfn.yaml \
  --region us-east-1 \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    GitHubOwner=mbonig \
    GitHubRepo=car \
    OidcProviderArn=arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com
```

Grab the role ARN from the stack's `RoleArn` output and set it as the
`AWS_DEPLOY_ROLE_ARN` repo secret on GitHub. The trust policy allows the role
to be assumed from `refs/tags/v*` (release pipeline) and `refs/heads/main`
(workflow_dispatch redeploys); both ECR push and the application stack's
resource APIs are scoped in the inline policies of that template.

## Deploying

Tag a release and push:

```sh
git tag v0.1.0
git push origin v0.1.0
```

The workflow builds both images for `linux/arm64`, pushes them to ECR, and
runs `aws cloudformation deploy` with `ImageTag=v0.1.0`.

VPC and subnets are inlined as literals in `cloudformation.yaml`
(vpc-0bada51e7f9ff3bda + the three public/private subnets in the shared
us-east-1 account). A direct CLI deploy is therefore just:

```sh
aws cloudformation deploy \
  --stack-name car-dev \
  --region us-east-1 \
  --template-file cloudformation.yaml \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides ImageTag=v0.1.0
```

If the underlying network ever changes, edit the literals at each callsite
(security groups, NLB, ASG, lobby service, sidecar env) — the comment block
at the top of `cloudformation.yaml` lists every spot that holds an ID.

## Outputs

After deploy, retrieve the lobby endpoint:

```sh
aws cloudformation describe-stacks \
  --stack-name car-dev \
  --region us-east-1 \
  --query 'Stacks[0].Outputs[?OutputKey==`ServerHost`].OutputValue' \
  --output text
```

Set `COPS_SERVER_HOST=<that-dns>` and `COPS_SERVER_PORT=24565` in client
builds (or via the `application/network/server_host` / `server_port` project
settings before exporting).

## Local container smoke test

```sh
docker buildx build --platform linux/arm64 -t car:dev .
docker run --rm \
  -e COPS_MODE=lobby \
  -e COPS_PORT=24565 \
  -e COPS_HEALTH_PORT=4434 \
  -e COPS_SIDECAR_URL=http://127.0.0.1:8080 \
  -p 24565:24565/udp -p 4434:4434/tcp \
  car:dev
```

Local dev with a Godot editor build still works the same — `godot --headless
-- --server` boots the monolithic server on 24565 with the existing in-process
lobby + game model. The lobby/game split only activates when `COPS_MODE` is
set.
