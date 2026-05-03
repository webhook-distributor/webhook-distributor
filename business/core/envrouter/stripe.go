package envrouter

import (
	"encoding/json"
	"fmt"
)

// stripeEnv extracts the target env from a Stripe event body. It prefers the
// configured metadata key on data.object.metadata, falling back to livemode
// (true → "live", false → "test").
func stripeEnv(body []byte, metadataKey string) (string, error) {
	var event struct {
		Livemode bool `json:"livemode"`
		Data     struct {
			Object map[string]interface{} `json:"object"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &event); err != nil {
		return "", fmt.Errorf("stripe: parse body: %w", err)
	}
	if metadataKey != "" {
		if meta, _ := event.Data.Object["metadata"].(map[string]interface{}); meta != nil {
			if v, ok := meta[metadataKey].(string); ok && v != "" {
				return normalize(v), nil
			}
		}
	}
	if event.Livemode {
		return "live", nil
	}
	return "test", nil
}
