---
title: "Stop storing AWS keys in GitHub: use OIDC and short-lived credentials"
published: false
tags: aws, github, devops, security
---

# Stop storing AWS keys in GitHub: use OIDC and short-lived credentials

## Introduction

Many GitHub Actions workflows deploy to AWS with an IAM user. Someone creates an access key, pastes it into GitHub secrets, and forgets about it. That key never expires. If it leaks, it works until someone finds it and deletes it.

OpenID Connect (OIDC) removes the key. GitHub gives each workflow run a signed token. AWS checks the token and hands the run temporary credentials. The credentials expire on their own. No key is stored anywhere.

In this guide you build the setup twice: once by hand in the console, then with one CloudFormation stack. You then prove two things:

1. A run on `main` gets credentials and uploads a file to S3.
2. A run on any other branch is refused by AWS.

The second point is the important one. OIDC is only safe when the role says exactly who may use it.

Repo with all files: https://github.com/Gbengard/gha-aws-oidc-demo

## Architecture

(Diagram: see `architecture/diagram-plan.md`. Insert the image here.)

Flow, left to right:

1. A push starts the workflow in GitHub Actions.
2. GitHub creates a signed token for that run.
3. The action `aws-actions/configure-aws-credentials` sends the token to AWS STS and asks to assume the role.
4. AWS checks the token against the IAM OIDC provider and the role's trust policy.
5. If the checks pass, STS returns temporary credentials.
6. The workflow uses them to write to an S3 bucket.

## How the pieces fit

**The OIDC provider** tells your AWS account that it may trust tokens from `https://token.actions.githubusercontent.com`. It is created once per account.

**The role** is what the workflow becomes. Its trust policy decides who may become it. Its permissions policy decides what it can do after that.

**Two claims in the token matter:**
- `aud` (audience) must be `sts.amazonaws.com`.
- `sub` (subject) says which repo and which branch started the run.

**The `sub` format depends on when the repo was created.** GitHub's changelog says repos created after 15 July 2026 use an immutable format. It adds the numeric owner ID and repo ID after each name, with an `@`:

```text
old format:  repo:Gbengard/gha-aws-oidc-demo:ref:refs/heads/main
new format:  repo:Gbengard@<OWNER_ID>/gha-aws-oidc-demo@<REPO_ID>:ref:refs/heads/main
```

The IDs never change, even if the repo is renamed or the name is reused later. Older repos keep the old format unless you opt in. Your trust policy must use the format your repo really sends. The guide shows how to read it from a real token.

**Why `sub` matters.** The GitHub and AWS docs both advise checking the `sub` key in the trust policy. Without it, the role trusts tokens from GitHub in general, not from your repo. Here the trust policy uses an exact match, so only `main` of this one repo can assume the role. If the match is wrong in any way, AWS refuses the run.

**`id-token: write`** in the workflow lets the run request a token. The GitHub docs say it does not give the workflow write access to any resource.

**Custom claims.** The GitHub docs say custom claims are not supported with AWS. So the trust policy can only use the standard claims.

## Before you start

You need: an AWS account, a GitHub account, AWS CLI v2, and Git. Region: `us-east-1`.

Cost: not confirmed against current pricing pages. The resources are one IAM provider, one IAM role and one small S3 bucket. S3 charges for storage and requests, which are tiny here. Check the S3 pricing page before you start.

| Thing | Name |
|---|---|
| GitHub repo | `gha-aws-oidc-demo` (public) |
| Workflow file | `.github/workflows/oidc-demo.yml` |
| Blocked branch | `blocked-test` |
| Debug workflow | `.github/workflows/debug-token.yml` |
| OIDC provider URL | `https://token.actions.githubusercontent.com` |
| Audience | `sts.amazonaws.com` |
| IAM role | `gha-oidc-demo-role` |
| Role policy | `gha-oidc-demo-s3` (inline) |
| S3 bucket | `gha-oidc-demo-<ACCOUNT_ID>-us-east-1` |
| Upload prefix | `uploads/` |
| Stack | `gha-oidc-demo` |
| Repo variables | `AWS_ROLE_ARN`, `AWS_ACCOUNT_ID` |

The manual and automated paths use the same names. Finish the manual teardown before you start the automated path.

Check if your account already has the provider:

```bash
aws iam list-open-id-connect-providers
```

If you see `token.actions.githubusercontent.com` in the output, an earlier project created it. Skip Part 3 of the manual path. For the automated path, set `CreateOidcProvider=false` (see that section).

### Find your `sub` value

You need two numbers: the ID of the GitHub owner and the ID of the repo. The easiest way is to read them from a real token, because that is exactly what AWS will compare.

1. Create your repo and push the project files to `main` (Part 1 of the manual path). Your repo must exist first, because the IDs belong to it. The main workflow will fail on this push. That is fine.
2. In the **Actions** tab, choose **debug-token**, then **Run workflow**.
3. Open the step "Print token claims". It prints a line like this:

```text
sub = repo:Gbengard@13391921/gha-aws-oidc-demo@1495328859:ref:refs/heads/main
```

Use your own value everywhere this guide shows `<OWNER_ID>` and `<REPO_ID>`. The workflow does not call AWS and does not print the token.

The GitHub API gives the same numbers: `https://api.github.com/repos/<OWNER>/<REPO>` returns the repo ID as `id` and the owner ID as `owner.id`. I did not run this call myself, so trust the token output first.

If your `sub` has no numbers (an older repo), use the old format and leave the ID parameters empty in the CloudFormation path.

Clone the repo and use the files in it:

```bash
git clone https://github.com/Gbengard/gha-aws-oidc-demo.git
cd gha-aws-oidc-demo
```

If you want your own copy, create a new public repo named `gha-aws-oidc-demo` and push these files to `main`. Replace `Gbengard` with your GitHub user name in the trust policy.

## Where to watch what happens

- **GitHub:** the Actions tab of the repo. Open a run, then the step named "Get temporary AWS credentials".
- **S3:** the bucket, under the `uploads/` prefix.
- **CloudTrail:** Event history, filter by event name `AssumeRoleWithWebIdentity`. You will see one allowed and one denied call. Events can take a few minutes to show up.

## Manual approach in the console

Button names below come from the AWS Security Blog for the provider steps. Role, S3 and GitHub names are from memory and are **not confirmed by screenshot**. If a label is different on your screen, tell me and I will fix the guide.

### Part 1. Create the repo

1. On GitHub, create a new public repo named `gha-aws-oidc-demo`.
2. Push the files from this project to `main`. The workflow will fail on this first push because AWS is not set up yet. That is fine.

### Part 2. Create the bucket

1. Open the S3 console and choose **Create bucket**.
2. Name: `gha-oidc-demo-<ACCOUNT_ID>-us-east-1`. Region: US East (N. Virginia).
3. Leave **Block all public access** turned on. Choose **Create bucket**.

### Part 3. Add the OIDC provider

1. Open the IAM console. In the left menu choose **Identity providers**, then **Add provider**.
2. Provider type: **OpenID Connect**.
3. Provider URL: `https://token.actions.githubusercontent.com`
4. Audience: `sts.amazonaws.com`
5. Choose **Add provider**.

AWS announced in 2024 that new OIDC providers no longer need a thumbprint you type in. IAM fetches it, and for GitHub it is not used to validate the certificate.

### Part 4. Create the role

1. In IAM, choose **Roles**, then **Create role**.
2. Trusted entity type: **Web identity**.
3. Identity provider: `token.actions.githubusercontent.com`. Audience: `sts.amazonaws.com`.
4. Fill in the GitHub organization (your user name), repository (`gha-aws-oidc-demo`) and branch (`main`) fields if the wizard shows them.
5. Skip the permissions page for now. Name the role `gha-oidc-demo-role` and create it.
6. Open the role, then the **Trust relationships** tab. Check the policy line by line. In a real run the wizard wrote the user name in lowercase, used `StringLike`, and repeated the `sub` value twice. It also had no way to know the numeric IDs. Edit the policy so it matches this, using the exact `sub` value you read from the debug workflow, in the same upper and lower case:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": "repo:Gbengard@<OWNER_ID>/gha-aws-oidc-demo@<REPO_ID>:ref:refs/heads/main"
        }
      }
    }
  ]
}
```

7. On the **Permissions** tab, add an inline policy named `gha-oidc-demo-s3`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "s3:PutObject",
      "Resource": "arn:aws:s3:::gha-oidc-demo-<ACCOUNT_ID>-us-east-1/uploads/*"
    },
    {
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::gha-oidc-demo-<ACCOUNT_ID>-us-east-1",
      "Condition": { "StringLike": { "s3:prefix": "uploads/*" } }
    }
  ]
}
```

8. Copy the role ARN.

### Part 5. Tell the workflow about the role

The role ARN and account ID are not secrets, so use repository **variables**, not secrets.

1. In the GitHub repo open **Settings**, then **Secrets and variables**, then **Actions**, then the **Variables** tab.
2. Add `AWS_ROLE_ARN` with the role ARN.
3. Add `AWS_ACCOUNT_ID` with your 12-digit account ID.

### Part 6. Run the passing case

1. Push any small change to `main`, or open the Actions tab and run the workflow by hand with **Run workflow**.
2. Open the run. The step "Show who I am" prints an assumed-role ARN that ends with a session name starting with `gha-`.
3. In S3, open the `uploads/` prefix. You will see `run-<id>.txt`.

### Part 7. Run the blocked case

```bash
git checkout -b blocked-test
git commit --allow-empty -m "run from another branch"
git push -u origin blocked-test
```

The workflow starts, but the step "Get temporary AWS credentials" fails. The action retries 12 times with growing waits before it gives up, so this step takes a couple of minutes to fail. AWS refused the token because its `sub` ends in `refs/heads/blocked-test`, not `refs/heads/main`. No file is uploaded.

Now open CloudTrail Event history and look for `AssumeRoleWithWebIdentity`. You should see both calls.

## Teardown for the manual approach

Delete in this order. Chain the commands with `&&`.

1. Empty and delete the bucket:

```bash
bash tools/empty-bucket.sh && \
aws s3api delete-bucket --bucket gha-oidc-demo-$(aws sts get-caller-identity --query Account --output text)-us-east-1 --region us-east-1
```

2. In IAM, open the role `gha-oidc-demo-role` and choose **Delete**. The inline policy goes with it.
3. In IAM, **Identity providers**: delete `token.actions.githubusercontent.com` only if you created it in Part 3 and no other project uses it.
4. In GitHub, delete the variables `AWS_ROLE_ARN` and `AWS_ACCOUNT_ID`, delete the `blocked-test` branch, and delete the repo if you do not need it.
5. Check what is left:

```bash
bash tools/cleanup-leftovers.sh
```

CloudTrail Event history needs no cleanup.

## Automated approach with CloudFormation

One stack creates the provider, the role and the bucket. There is no manual step between resources, so one stack is enough. The only manual step is the two repo variables, which come after deploy.

1. Deploy:

```bash
aws cloudformation deploy \
  --stack-name gha-oidc-demo \
  --template-file cloudformation/oidc-stack.yaml \
  --capabilities CAPABILITY_NAMED_IAM \
  --region us-east-1
```

If your account already has the GitHub provider, deploy with these extra parameters instead:

```bash
  --parameter-overrides CreateOidcProvider=false \
    ExistingProviderArn=arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com
```

Pass the IDs you found in "Find your `sub` value", and your own user and repo names if they differ from the defaults:

```bash
  --parameter-overrides GitHubOwner=<user> GitHubRepo=<repo> \
    GitHubOwnerId=<OWNER_ID> GitHubRepoId=<REPO_ID>
```

If you combine this with the `CreateOidcProvider=false` option above, put all parameters after one `--parameter-overrides`. For an older repo that sends the name-only subject, leave out the two ID parameters.

2. Read the outputs:

```bash
aws cloudformation describe-stacks --stack-name gha-oidc-demo --region us-east-1 \
  --query 'Stacks[0].Outputs' --output table
```

3. Add the repo variables `AWS_ROLE_ARN` (the `RoleArn` output) and `AWS_ACCOUNT_ID`, as in Part 5 of the manual path.
4. Run the passing case and the blocked case, as in Parts 6 and 7.

The template creates the provider with a thumbprint value because the CloudFormation docs I found disagree on whether the property is required. For GitHub, AWS says the thumbprint is not used to validate the certificate. The value is `6938fd4d98bab03faadb97b34396831e3780aea1`, the one shown in the AWS Security Blog. I did not re-check that this is GitHub's current certificate thumbprint.

## Teardown for the automated approach

```bash
bash tools/empty-bucket.sh && \
aws cloudformation delete-stack --stack-name gha-oidc-demo --region us-east-1 && \
aws cloudformation wait stack-delete-complete --stack-name gha-oidc-demo --region us-east-1
```

The stack must not own anything you added by hand. The bucket must be empty or the delete fails, which is why the first command runs before the second. Then delete the GitHub variables and the `blocked-test` branch, and run:

```bash
bash tools/cleanup-leftovers.sh
```

If the stack was deployed with `CreateOidcProvider=false`, the provider belongs to someone else and stays.

## Troubleshooting

### `Not authorized to perform sts:AssumeRoleWithWebIdentity` on the `main` branch

The step "Get temporary AWS credentials" retried 12 times and then failed with:

```text
Error: Could not assume role with OIDC: Not authorized to perform sts:AssumeRoleWithWebIdentity
```

The same message appears when a run is correctly refused (for example on `blocked-test`), so check which branch the run used first.

On `main`, the trust policy expected the old name-only `sub`:

```text
repo:Gbengard/gha-aws-oidc-demo:ref:refs/heads/main
```

The repo was created after 15 July 2026, so GitHub sent the immutable format. The `debug-token` workflow printed:

```text
sub = repo:Gbengard@13391921/gha-aws-oidc-demo@1495328859:ref:refs/heads/main
```

Fix: put exactly that value in the trust policy, under `StringEquals`. In CloudFormation, pass `GitHubOwnerId` and `GitHubRepoId`. Then run the workflow again.

How to check the policy:

```bash
aws iam get-role --role-name gha-oidc-demo-role --query Role.AssumeRolePolicyDocument
```

Rule of thumb: when AWS says "Not authorized" for a run that should pass, do not guess. Print the real token claims and compare them to the trust policy.

### The console wizard wrote a different trust policy than expected

In the same run, the wizard had written the user name in lowercase (`gbengard`), repeated the same `sub` value twice, and used `StringLike`. This was not the cause of the failure above, because the IDs were also missing. Still, edit the policy to an exact `StringEquals` match after the wizard creates it.

## Conclusion

You now have a GitHub workflow that deploys to AWS with no stored key. The credentials last for one session. The trust policy limits them to one repo and one branch, and you saw AWS refuse a run from a different branch.

Ideas to extend it:
- Use a GitHub Environment so only runs that target `prod` can assume the role. The `sub` value then ends in `environment:prod`.
- Allow pull requests with a separate, read-only role. Check the GitHub OIDC reference for the exact `sub` value of a pull request run.
- Find old IAM user access keys in your account and replace them with roles.
