// Package natsx provides NATS connection helpers used by the sink (publisher)
// and forwarder (consumer).
package natsx

import (
	"context"
	"errors"
	"fmt"
	"log"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/nats-io/nats.go"
)

// ErrDisconnected is returned by Publish when the underlying NATS connection
// is not currently up.
var ErrDisconnected = errors.New("nats: not connected")

// PublisherConfig configures Publisher's connection retry behavior and the
// JetStream stream/subject layout it should ensure on connect.
type PublisherConfig struct {
	URL           string
	Stream        string
	SubjectPrefix string
	InitialDelay  time.Duration
	MaxDelay      time.Duration
	Timeout       time.Duration
	MaxAttempts   int
}

// Publisher owns a NATS connection plus a JetStream context, transparently
// reconnecting if the link drops. It is safe for concurrent use.
type Publisher struct {
	cfg         PublisherConfig
	conn        *nats.Conn
	js          nats.JetStreamContext
	mu          sync.RWMutex
	connected   int32 // atomic
	ctx         context.Context
	cancel      context.CancelFunc
	reconnectCh chan struct{}
}

// NewPublisher builds a Publisher with the given configuration. Connect must
// be called before publishing.
func NewPublisher(cfg PublisherConfig) *Publisher {
	ctx, cancel := context.WithCancel(context.Background())
	return &Publisher{
		cfg:         cfg,
		ctx:         ctx,
		cancel:      cancel,
		reconnectCh: make(chan struct{}, 1),
	}
}

// IsConnected reports whether the underlying NATS link is currently up.
func (p *Publisher) IsConnected() bool {
	return atomic.LoadInt32(&p.connected) == 1
}

// SubjectPrefix returns the configured subject prefix (without the env suffix).
func (p *Publisher) SubjectPrefix() string {
	return strings.TrimSuffix(p.cfg.SubjectPrefix, ".")
}

// Connect establishes the initial NATS connection with retry and exponential
// backoff. The configured stream is created if it does not yet exist.
func (p *Publisher) Connect() error {
	return p.connectWithRetry()
}

// Close cancels the publisher's background work and closes the NATS link.
func (p *Publisher) Close() {
	p.cancel()
	p.mu.Lock()
	if p.conn != nil {
		p.conn.Close()
	}
	p.mu.Unlock()
}

// StartReconnectLoop runs reconnection attempts in a goroutine whenever the
// disconnect handler signals a dropped link.
func (p *Publisher) StartReconnectLoop() {
	go func() {
		for {
			select {
			case <-p.ctx.Done():
				return
			case <-p.reconnectCh:
				if !p.IsConnected() {
					log.Println("natsx: starting reconnection process")
					if err := p.connectWithRetry(); err != nil {
						log.Printf("natsx: reconnection failed: %v", err)
					}
				}
			}
		}
	}()
}

// Publish sends data on `<SubjectPrefix>.<env>`. It returns the resolved
// subject so callers can include it in their observability output.
func (p *Publisher) Publish(env string, data []byte) (subject string, err error) {
	p.mu.RLock()
	js := p.js
	p.mu.RUnlock()

	if js == nil || !p.IsConnected() {
		return "", ErrDisconnected
	}
	subject = p.SubjectPrefix() + "." + env
	if _, err := js.Publish(subject, data); err != nil {
		return subject, fmt.Errorf("natsx: publish %s: %w", subject, err)
	}
	return subject, nil
}

func (p *Publisher) connectWithRetry() error {
	delay := p.cfg.InitialDelay
	maxDelay := p.cfg.MaxDelay
	timeout := p.cfg.Timeout
	maxAttempts := p.cfg.MaxAttempts

	ctx, cancel := context.WithTimeout(p.ctx, timeout)
	defer cancel()

	for attempt := 1; attempt <= maxAttempts; attempt++ {
		if ctx.Err() != nil {
			return fmt.Errorf("connection timeout after %v", timeout)
		}

		log.Printf("natsx: connecting to NATS (attempt %d/%d)", attempt, maxAttempts)
		if err := p.establishConnection(); err == nil {
			log.Println("natsx: connected to NATS")
			return nil
		} else {
			log.Printf("natsx: attempt %d failed: %v", attempt, err)
			if attempt == maxAttempts {
				return fmt.Errorf("failed to connect after %d attempts: %w", maxAttempts, err)
			}
		}

		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(delay):
		}

		delay *= 2
		if delay > maxDelay {
			delay = maxDelay
		}
	}
	return fmt.Errorf("exhausted all connection attempts")
}

func (p *Publisher) establishConnection() error {
	opts := []nats.Option{
		nats.Timeout(10 * time.Second),
		nats.DisconnectErrHandler(p.handleDisconnect),
		nats.ReconnectHandler(p.handleReconnect),
		nats.ClosedHandler(p.handleClosed),
	}

	conn, err := nats.Connect(p.cfg.URL, opts...)
	if err != nil {
		return err
	}
	js, err := conn.JetStream()
	if err != nil {
		conn.Close()
		return err
	}

	streamSubjects := []string{p.SubjectPrefix() + ".>"}
	if _, err := js.AddStream(&nats.StreamConfig{
		Name:     p.cfg.Stream,
		Subjects: streamSubjects,
	}); err != nil {
		log.Printf("natsx: stream may already exist: %v", err)
	}

	p.mu.Lock()
	p.conn = conn
	p.js = js
	p.mu.Unlock()

	atomic.StoreInt32(&p.connected, 1)
	return nil
}

func (p *Publisher) handleDisconnect(_ *nats.Conn, err error) {
	atomic.StoreInt32(&p.connected, 0)
	log.Printf("natsx: disconnected from NATS: %v", err)
	select {
	case p.reconnectCh <- struct{}{}:
	default:
	}
}

func (p *Publisher) handleReconnect(_ *nats.Conn) {
	atomic.StoreInt32(&p.connected, 1)
	log.Println("natsx: reconnected to NATS")
}

func (p *Publisher) handleClosed(_ *nats.Conn) {
	atomic.StoreInt32(&p.connected, 0)
	log.Println("natsx: connection closed")
}
