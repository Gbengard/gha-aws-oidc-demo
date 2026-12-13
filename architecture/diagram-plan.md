# Diagram plan (left to right)

Boxes and arrows:
1. GitHub repo (push to `main` or `blocked-test`) -> GitHub Actions runner
2. GitHub OIDC provider (token.actions.githubusercontent.com) -> runner: "signed token (aud, sub)"
3. Runner -> AWS STS: "AssumeRoleWithWebIdentity + token"
4. Inside the AWS account: IAM OIDC provider + IAM role `gha-oidc-demo-role` (trust policy: aud + sub). STS checks both.
5. STS -> runner: "temporary credentials" (green arrow on `main`, red X on `blocked-test`)
6. Runner -> S3 bucket `uploads/`
7. CloudTrail beside STS: records both calls.

No draw.io file yet. Icon names must be checked against Sidebar-AWS4.js first (Prompt F).
