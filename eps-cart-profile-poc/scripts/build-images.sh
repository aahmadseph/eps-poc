#!/bin/bash
# Build Docker images for cart-service and profile-service
# and load them into minikube's Docker daemon.
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
POC_DIR="$SCRIPT_DIR/.."
DOCKER_DIR="$POC_DIR/docker"

CART_SRC="/Users/Afroz.ahmed/development/sephora/git-repos/dotcom-services-cart-service-app"
PROFILE_SRC="/Users/Afroz.ahmed/development/sephora/git-repos/bi-services-profile-service-app/profile-service"

echo "=== Building Cart Service JAR (JDK 17) ==="
cd "$CART_SRC"
JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home \
  mvn clean package -DskipTests -pl cart-commons,cart-service -q
CART_JAR=$(ls "$CART_SRC/cart-service/target/cart-service-"*.jar | grep -v original | head -1)
echo "Cart JAR: $CART_JAR"

echo ""
echo "=== Building Profile Service JAR (JDK 21) ==="
cd "$PROFILE_SRC"
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  mvn clean package -DskipTests -q
PROFILE_JAR=$(ls "$PROFILE_SRC/target/profile-service-"*.jar | grep -v original | head -1)
echo "Profile JAR: $PROFILE_JAR"

echo ""
echo "=== Building Docker images inside minikube ==="

# Point docker CLI to minikube's Docker daemon
eval $(minikube docker-env --profile=eps-zero-trust)

# Copy JARs next to Dockerfiles and build
cp "$CART_JAR" "$DOCKER_DIR/cart-service.jar"
cp "$PROFILE_JAR" "$DOCKER_DIR/profile-service.jar"

cd "$DOCKER_DIR"

echo "Building eps-poc/cart-service:latest ..."
docker build -f Dockerfile.cart-service -t eps-poc/cart-service:latest .

echo "Building eps-poc/profile-service:latest ..."
docker build -f Dockerfile.profile-service -t eps-poc/profile-service:latest .

# Clean up copied JARs
rm -f cart-service.jar profile-service.jar

echo ""
echo "=== Docker images built and loaded into minikube ==="
docker images | grep eps-poc
