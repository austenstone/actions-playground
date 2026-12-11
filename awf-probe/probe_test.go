package probe

import (
	"context"
	"net/http"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/testcontainers/testcontainers-go"
	"github.com/testcontainers/testcontainers-go/wait"
)

func TestContainerLifecycle(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Second)
	defer cancel()
	c, err := testcontainers.GenericContainer(ctx, testcontainers.GenericContainerRequest{
		ContainerRequest: testcontainers.ContainerRequest{
			Image:        "nginx:alpine",
			Name:         "route-probe-nginx",
			ExposedPorts: []string{"80/tcp"},
			WaitingFor:   wait.ForHTTP("/").WithPort("80/tcp"),
		},
		Started: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	endpoint, err := c.Endpoint(ctx, "http")
	if err != nil {
		t.Fatal(err)
	}
	client := http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{Proxy: nil}}
	response, err := client.Get(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("dynamic port returned %s", response.Status)
	}
	t.Logf("Dynamic port returned HTTP 200: %s", endpoint)

	result, err := exec.CommandContext(ctx, "docker", "ps", "-q", "--filter", "label=org.testcontainers.ryuk=true").CombinedOutput()
	if err != nil || strings.TrimSpace(string(result)) == "" {
		t.Fatalf("Ryuk not running: %s (%v)", result, err)
	}
	t.Log("Ryuk is running. Leaving the test container for Ryuk to remove.")
}
