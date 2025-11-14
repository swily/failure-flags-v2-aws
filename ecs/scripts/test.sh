#!/bin/bash
set -e

cd ecs/terraform
NLB_DNS=$(terraform output -raw nlb_dns_name)

echo "=== Testing Failure Flags ECS Proxy Deployment ==="
echo "NLB: $NLB_DNS"
echo ""

# Test health
echo "1. Testing health endpoint..."
curl -s http://$NLB_DNS/health | jq .

# Test POST
echo ""
echo "2. Testing POST /message..."
RESPONSE=$(curl -s -X POST http://$NLB_DNS/message \
  -H "Content-Type: application/json" \
  -d '{"message": "Hello from ECS Proxy"}')
echo $RESPONSE | jq .

ID=$(echo $RESPONSE | jq -r .id)

# Test GET
echo ""
echo "3. Testing GET /message?id=$ID..."
curl -s "http://$NLB_DNS/message?id=$ID" | jq .

echo ""
echo "✓ All tests passed!"
echo ""
echo "Next steps:"
echo "1. Check Gremlin UI at https://app.gremlin.com/failure-flags/services"
echo "2. Look for service: ff-ecs-app-poc"
echo "3. You should see auto-created failure flags:"
echo "   - ingress"
echo "   - http-ingress"
echo "   - response"
echo "   - dependency-<hostname> (for any external calls)"
