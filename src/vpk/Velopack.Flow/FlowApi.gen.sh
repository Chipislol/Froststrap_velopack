#!/usr/bin/env bash
# Regenerates FlowApi.g.cs from the Velopack Flow OpenAPI spec.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

dotnet tool update --global NSwag.ConsoleCore
nswag openapi2csclient /input:https://api.velopack.io/swagger/v1/swagger.json /output:FlowApi.g.cs /namespace:Velopack.Flow /classname:FlowApi
