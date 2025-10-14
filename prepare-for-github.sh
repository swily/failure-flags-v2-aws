#!/bin/bash
set -e

echo "🧹 Cleaning up repository for GitHub..."

# Remove sensitive files
echo "Removing sensitive files..."
rm -f config.yaml config_current.yaml config_current.yaml.bak
rm -f terraform.tfstate terraform.tfstate.backup
rm -f terraform.tfvars
rm -f function.zip

# Remove extra documentation files (keep only essential ones)
echo "Removing extra documentation..."
rm -f CURRENT_STATE_ANALYSIS.md
rm -f DEPLOYMENT_ANSWERS.md
rm -f PRODUCTION_DIAGNOSTIC_ANSWERS.md
rm -f PRODUCTION_LAMBDA_DIAGNOSTICS.md
rm -f README_FOR_GITHUB.md
rm -f RUNNING_THOUGHTS.md
rm -f SECRETS_MANAGER_APPROACH.md
rm -f SETUP_PLAN.md
rm -f SHARING_CHECKLIST.md
rm -f SSM_CONVERSION_PLAN.md
rm -f .gitignore.production

# Keep only these docs
echo "Keeping essential documentation:"
echo "  - README.md (main guide)"
echo "  - FAILURE_FLAGS_V2_AWS_PARAMETER_STORE_GUIDE.md (detailed guide)"
echo "  - PARAMETER_STORE_TROUBLESHOOTING.md (troubleshooting)"

# Check for sensitive data in remaining files
echo ""
echo "🔍 Checking for sensitive data..."
if grep -r "438c58ec\|856940208208\|d458060c\|2ae2bea5" \
  --exclude-dir=.git \
  --exclude-dir=node_modules \
  --exclude-dir=.terraform \
  --exclude="*.zip" \
  --exclude="prepare-for-github.sh" \
  . 2>/dev/null; then
  echo "⚠️  WARNING: Found potential sensitive data above!"
  echo "Please review and sanitize before committing."
else
  echo "✅ No obvious sensitive data found"
fi

echo ""
echo "📋 Files ready for commit:"
git status --short 2>/dev/null || ls -1

echo ""
echo "✅ Repository cleaned and ready for GitHub!"
echo ""
echo "Next steps:"
echo "1. Review changes: git status"
echo "2. Add files: git add ."
echo "3. Commit: git commit -m 'Add SSM Parameter Store support for Failure Flags v2'"
echo "4. Push: git push"
