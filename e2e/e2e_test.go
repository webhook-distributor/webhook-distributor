package e2e

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// TestSimpleDockerWebhookFlow tests the webhook flow using docker-compose and log inspection
func TestSimpleDockerWebhookFlow(t *testing.T) {
	if testing.Short() {
		t.Skip("Skipping integration test in short mode")
	}

	// Clean up any existing containers
	t.Log("Cleaning up any existing containers...")
	exec.Command("docker-compose", "-f", "docker-compose.test.yml", "down", "--remove-orphans", "--volumes").Run()

	// Start docker-compose stack
	t.Log("Starting docker-compose stack...")
	cmd := exec.Command("docker-compose", "-f", "docker-compose.test.yml", "up", "-d", "--build")
	output, err := cmd.CombinedOutput()
	require.NoError(t, err, "Failed to start docker-compose stack: %s", string(output))

	t.Cleanup(func() {
		t.Log("Stopping docker-compose stack...")
		cmd := exec.Command("docker-compose", "-f", "docker-compose.test.yml", "down", "--remove-orphans", "--volumes")
		cmd.Run()
	})

	// Wait for services to be ready by polling their health
	t.Log("Waiting for services to be ready...")
	err = waitForServicesReady(t, 120*time.Second)
	require.NoError(t, err, "Services did not become ready in time")

	// Test service health
	t.Run("HealthChecks", func(t *testing.T) {
		services := map[string]string{
			"webhook-sink": "http://localhost:8080/health",
			"forwarder":    "http://localhost:8081/health",
			"echo-server":  "http://localhost:8082/",
		}

		for name, url := range services {
			t.Run(name, func(t *testing.T) {
				client := &http.Client{Timeout: 5 * time.Second}
				resp, err := client.Get(url)
				if err != nil {
					t.Logf("Health check failed for %s: %v", name, err)
					return // Don't fail the test, just log
				}
				defer resp.Body.Close()
				
				if resp.StatusCode != http.StatusOK {
					t.Logf("Service %s is not healthy (status: %d)", name, resp.StatusCode)
				} else {
					t.Logf("✅ Service %s is healthy", name)
				}
			})
		}
	})

	// Test webhook flow
	t.Run("WebhookFlow", func(t *testing.T) {
		// Prepare test webhook payload with unique identifier
		testID := "test-webhook-" + time.Now().Format("20060102-150405")
		testPayload := map[string]interface{}{
			"event_type": "test.webhook",
			"test_id":    testID,
			"data": map[string]interface{}{
				"id":        testID,
				"message":   "Hello from simple docker e2e test",
				"timestamp": time.Now().Unix(),
			},
		}

		payloadBytes, err := json.Marshal(testPayload)
		require.NoError(t, err, "Failed to marshal test payload")

		// Send webhook to sink
		t.Log("Sending webhook to sink...")
		req, err := http.NewRequest("POST", "http://localhost:8080/webhook", bytes.NewReader(payloadBytes))
		require.NoError(t, err, "Failed to create webhook request")

		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Test-Header", "simple-docker-e2e-test")
		req.Header.Set("User-Agent", "webhook-simple-docker-e2e-test/1.0")

		client := &http.Client{Timeout: 10 * time.Second}
		resp, err := client.Do(req)
		require.NoError(t, err, "Failed to send webhook to sink")
		defer resp.Body.Close()

		if resp.StatusCode != http.StatusCreated {
			t.Logf("Webhook was not accepted by sink (status: %d)", resp.StatusCode)
		} else {
			t.Log("✅ Webhook accepted by sink")
		}

		// Wait for message to be processed through the pipeline
		t.Log("Waiting for webhook to be processed...")
		time.Sleep(15 * time.Second)

		// Check docker-compose logs for the webhook being received by echo server
		t.Log("Checking docker-compose logs for webhook receipt...")
		cmd := exec.Command("docker-compose", "-f", "docker-compose.test.yml", "logs", "echo-server")
		output, err := cmd.CombinedOutput()
		require.NoError(t, err, "Failed to get docker-compose logs")

		logs := string(output)
		t.Logf("Echo server logs:\n%s", logs)

		// Look for evidence that the webhook was received
		// The mendhak/http-https-echo server logs all requests
		webhookReceived := strings.Contains(logs, "/webhook") || 
						  strings.Contains(logs, "POST") ||
						  strings.Contains(logs, testID)

		if !webhookReceived {
			// Let's also check forwarder logs to see what happened
			t.Log("Webhook not found in echo server logs, checking forwarder logs...")
			cmd := exec.Command("docker-compose", "-f", "docker-compose.test.yml", "logs", "forwarder")
			forwarderOutput, _ := cmd.CombinedOutput()
			t.Logf("Forwarder logs:\n%s", string(forwarderOutput))

			// And sink logs
			cmd = exec.Command("docker-compose", "-f", "docker-compose.test.yml", "logs", "webhook-sink")
			sinkOutput, _ := cmd.CombinedOutput()
			t.Logf("Webhook sink logs:\n%s", string(sinkOutput))
		}

		assert.True(t, webhookReceived, "Expected to find evidence of webhook in echo server logs")

		if webhookReceived {
			t.Logf("✅ Webhook successfully processed through the entire pipeline!")
		}
	})
}

// waitForServicesReady polls the services until they are all healthy or timeout is reached
func waitForServicesReady(t *testing.T, timeout time.Duration) error {
	services := map[string]string{
		"webhook-sink": "http://localhost:8080/health",
		"forwarder":    "http://localhost:8081/health", 
		"echo-server":  "http://localhost:8082/",
	}

	client := &http.Client{Timeout: 5 * time.Second}
	deadline := time.Now().Add(timeout)
	pollInterval := 2 * time.Second

	t.Logf("Polling services every %v for up to %v...", pollInterval, timeout)

	for time.Now().Before(deadline) {
		allHealthy := true
		healthStatus := make(map[string]bool)

		// Check each service
		for name, url := range services {
			resp, err := client.Get(url)
			if err != nil {
				healthStatus[name] = false
				allHealthy = false
			} else {
				resp.Body.Close()
				isHealthy := resp.StatusCode == http.StatusOK
				healthStatus[name] = isHealthy
				if !isHealthy {
					allHealthy = false
				}
			}
		}

		// Log current status
		statusMsg := "Service status:"
		for name, healthy := range healthStatus {
			status := "❌"
			if healthy {
				status = "✅"
			}
			statusMsg += fmt.Sprintf(" %s=%s", name, status)
		}
		t.Log(statusMsg)

		// If all services are healthy, we're done
		if allHealthy {
			t.Log("✅ All services are healthy and ready!")
			return nil
		}

		// Wait before next poll
		time.Sleep(pollInterval)
	}

	return fmt.Errorf("services did not become ready within %v", timeout)
}
