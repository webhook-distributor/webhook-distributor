package envrouter

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
)

// unitEnv extracts the env from a Unit webhook. It tries the configured tag on
// the first event's attributes.tags, then the last URL path segment, then a
// caller-supplied default. An error is returned only when all three fail.
func unitEnv(body []byte, r *http.Request, tagKey, defaultEnv string) (string, error) {
	if tagKey != "" {
		if env := unitEnvFromTags(body, tagKey); env != "" {
			return env, nil
		}
	}
	if env := unitEnvFromPath(r); env != "" {
		return env, nil
	}
	if defaultEnv != "" {
		return normalize(defaultEnv), nil
	}
	return "", fmt.Errorf("unit: no env in payload tags (attributes.tags.%s), URL path, or default", tagKey)
}

func unitEnvFromPath(r *http.Request) string {
	if r == nil {
		return ""
	}
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	for i := len(parts) - 1; i >= 0; i-- {
		if parts[i] != "" {
			return normalize(parts[i])
		}
	}
	return ""
}

// unitEnvFromTags reads the first event in a Unit payload and returns
// attributes.tags[tagKey]. It handles both single-object and array data shapes.
func unitEnvFromTags(body []byte, tagKey string) string {
	var withData struct {
		Data json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal(body, &withData); err != nil || withData.Data == nil {
		return ""
	}
	if env := tagFromArray(withData.Data, tagKey); env != "" {
		return env
	}
	return tagFromObject(withData.Data, tagKey)
}

func tagFromArray(data json.RawMessage, tagKey string) string {
	var arr []map[string]interface{}
	if err := json.Unmarshal(data, &arr); err != nil || len(arr) == 0 {
		return ""
	}
	return readTag(arr[0], tagKey)
}

func tagFromObject(data json.RawMessage, tagKey string) string {
	var obj map[string]interface{}
	if err := json.Unmarshal(data, &obj); err != nil {
		return ""
	}
	return readTag(obj, tagKey)
}

func readTag(m map[string]interface{}, tagKey string) string {
	attrs, _ := m["attributes"].(map[string]interface{})
	if attrs == nil {
		return ""
	}
	tags, _ := attrs["tags"].(map[string]interface{})
	if tags == nil {
		return ""
	}
	v, ok := tags[tagKey].(string)
	if !ok || v == "" {
		return ""
	}
	return normalize(v)
}
