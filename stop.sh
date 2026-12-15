#!/usr/bin/env bash
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/common.sh"

echo "🛑 Stopping ChemFoam daemon..."
stop_all
echo "✅ ChemFoam has been completely stopped."
