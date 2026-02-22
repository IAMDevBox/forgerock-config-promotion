# ForgeRock Config Promotion Scripts

Automated configuration promotion pipeline for **ForgeRock Access Management (AM)** and **Identity Management (IDM)** — move configurations from dev → staging → production with validation, dry-run support, and CI/CD integration.

## Features

- **AM config export**: Authentication trees, OAuth2 clients, SAML entities, services via REST API + Amster
- **IDM config export**: Managed objects, sync mappings, connectors, email templates
- **Configuration validation**: JSON syntax, secret detection, tree integrity, environment-specific URL checks
- **Promotion pipeline**: Source → target with `--dry-run` mode for safe testing
- **GitHub Actions**: Ready-to-use CI/CD pipeline with environment-based approvals
- **Multi-environment**: dev → staging → prod with separate credentials per environment

> **Full Tutorial**: [ForgeRock Config Promotion: Moving AM IDM Configurations from Dev to Production](https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/) on IAMDevBox.com

## Quick Start

```bash
# 1. Clone
git clone https://github.com/IAMDevBox/forgerock-config-promotion.git
cd forgerock-config-promotion

# 2. Configure
cp config/promotion.env.example config/promotion.env
# Edit with your ForgeRock environment URLs and credentials

# 3. Export from dev
chmod +x scripts/*.sh
./scripts/export_am_config.sh     # Export AM configuration
./scripts/export_idm_config.sh    # Export IDM configuration

# 4. Validate
./scripts/validate_config.sh exported-config/am-config/latest/

# 5. Promote to staging (dry-run first)
./scripts/promote_config.sh --source dev --target staging --dry-run

# 6. Promote for real
./scripts/promote_config.sh --source dev --target staging
```

## Scripts

| Script | Description |
|--------|-------------|
| `scripts/export_am_config.sh` | Export AM config (trees, OAuth2 clients, SAML, services) via REST API |
| `scripts/export_idm_config.sh` | Export IDM config (managed objects, sync mappings, connectors) |
| `scripts/validate_config.sh` | Validate exported config (JSON syntax, secrets, tree integrity, URLs) |
| `scripts/promote_config.sh` | Promote config from source to target environment |

## Promotion Workflow

```
┌─────────┐     ┌──────────┐     ┌─────────────┐     ┌────────────┐
│  Export  │ ──▶ │ Validate │ ──▶ │  Dry-Run    │ ──▶ │  Promote   │
│  (dev)   │     │  (JSON,  │     │  (staging)  │     │  (staging  │
│          │     │  secrets,│     │             │     │   or prod) │
│          │     │  trees)  │     │             │     │            │
└─────────┘     └──────────┘     └─────────────┘     └────────────┘
```

## Validation Checks

The `validate_config.sh` script performs 5 categories of checks:

1. **JSON syntax** — Every `.json` file must be valid JSON
2. **Secret detection** — Flags files containing password/secret/apiKey values
3. **Tree integrity** — Authentication trees must have nodes and entry points
4. **Environment URLs** — Warns about localhost, dev, staging URLs in configs
5. **File size anomalies** — Flags empty or abnormally large files

## CI/CD with GitHub Actions

Copy `pipelines/github-actions.yml` to `.github/workflows/` in your config repo:

```bash
mkdir -p .github/workflows
cp pipelines/github-actions.yml .github/workflows/forgerock-promotion.yml
```

Configure GitHub repository secrets:

| Secret | Description |
|--------|-------------|
| `DEV_AM_URL` | Dev AM URL |
| `DEV_IDM_URL` | Dev IDM URL |
| `STAGING_AM_URL` | Staging AM URL |
| `STAGING_IDM_URL` | Staging IDM URL |
| `PROD_AM_URL` | Production AM URL |
| `PROD_IDM_URL` | Production IDM URL |
| `AM_ADMIN_USER` | AM admin username |
| `AM_ADMIN_PASSWORD` | AM admin password |
| `IDM_ADMIN_USER` | IDM admin username |
| `IDM_ADMIN_PASSWORD` | IDM admin password |

## Directory Structure

```
forgerock-config-promotion/
├── scripts/
│   ├── export_am_config.sh     # AM config export
│   ├── export_idm_config.sh    # IDM config export
│   ├── validate_config.sh      # Config validation
│   └── promote_config.sh       # Config promotion
├── config/
│   └── promotion.env.example   # Environment configuration template
├── pipelines/
│   └── github-actions.yml      # CI/CD pipeline template
├── templates/                   # (reserved for config templates)
└── README.md
```

## Related Resources

- [ForgeRock Config Promotion Guide](https://www.iamdevbox.com/posts/forgerock-config-promotion-moving-am-idm-configurations-from-dev-to-production/) — Full tutorial with step-by-step walkthrough
- [ForgeRock Backup and Restore Automation](https://www.iamdevbox.com/posts/forgerock-backup-and-restore-automation-complete-scripts-for-am-idm-and-ds/) — Production backup scripts
- [GitOps for ForgeRock with ArgoCD](https://www.iamdevbox.com/posts/gitops-for-forgerock-managing-identity-configuration-with-argocd/) — GitOps configuration management
- [ForgeRock Blue-Green Deployment](https://www.iamdevbox.com/posts/forgerock-blue-green-deployment-zero-downtime-upgrades-with-kubernetes/) — Zero-downtime upgrades
- [ForgeRock Infrastructure as Code with Terraform](https://www.iamdevbox.com/posts/forgerock-infrastructure-as-code-terraform-provider-for-identity-management/) — Terraform automation

## License

MIT License — see [LICENSE](LICENSE) for details.
