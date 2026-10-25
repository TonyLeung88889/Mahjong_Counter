# Dart official image — native arm64 on Mac Mini M4.
# Do not add --platform linux/amd64.
FROM dart:stable

WORKDIR /app

# Copy lockfiles first so pub get is cached when source changes.
COPY packages/scoring/pubspec.yaml packages/scoring/pubspec.yaml
WORKDIR /app/packages/scoring
RUN dart pub get

WORKDIR /app
COPY packages/scoring packages/scoring

WORKDIR /app/packages/scoring
RUN dart pub get

CMD ["dart", "test"]
