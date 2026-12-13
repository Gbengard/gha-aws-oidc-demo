# gha-aws-oidc-demo

GitHub Actions to AWS with OIDC. No stored access keys.

- `guide.md` the full walkthrough (manual console steps, then CloudFormation)
- `cloudformation/oidc-stack.yaml` provider, role, bucket
- `.github/workflows/oidc-demo.yml` the workflow
- `tools/` helper scripts, run with `bash`, not `./`
- `architecture/diagram-plan.md` what the diagram should show

Quick start (automated):

```bash
aws cloudformation deploy --stack-name gha-oidc-demo \
  --template-file cloudformation/oidc-stack.yaml \
  --capabilities CAPABILITY_NAMED_IAM --region us-east-1
```

Then add the repo variables `AWS_ROLE_ARN` and `AWS_ACCOUNT_ID`, push to `main` (passes), push to `blocked-test` (refused).

Teardown: `bash tools/empty-bucket.sh`, then delete the stack. See the guide.
