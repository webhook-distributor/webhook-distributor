package natsx

import (
	"context"
	"fmt"
	"log"
	"sync"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"
)

// ConsumerConfig configures a Consumer.
type ConsumerConfig struct {
	Stream       string
	Subject      string
	Durable      string
	MaxPullBatch int
}

// Consumer wraps a JetStream pull-iterator for a single durable consumer.
type Consumer struct {
	cfg ConsumerConfig
}

// NewConsumer returns a new Consumer.
func NewConsumer(cfg ConsumerConfig) *Consumer {
	if cfg.MaxPullBatch <= 0 {
		cfg.MaxPullBatch = 100
	}
	return &Consumer{cfg: cfg}
}

// Start binds to the configured stream, creates (or updates) the durable
// consumer, and dispatches each received message to handle in a fresh
// goroutine. Each message is acknowledged after handle returns.
//
// Start returns once the consumer is wired up; the message loop runs in the
// background until ctx is cancelled.
func (c *Consumer) Start(ctx context.Context, nc *nats.Conn, handle func(data []byte)) error {
	bindCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()

	js, err := jetstream.New(nc)
	if err != nil {
		return fmt.Errorf("natsx: jetstream context: %w", err)
	}
	stream, err := js.Stream(bindCtx, c.cfg.Stream)
	if err != nil {
		return fmt.Errorf("natsx: get stream %s: %w", c.cfg.Stream, err)
	}
	cons, err := stream.CreateOrUpdateConsumer(bindCtx, jetstream.ConsumerConfig{
		Durable:           c.cfg.Durable,
		FilterSubject:     c.cfg.Subject,
		DeliverPolicy:     jetstream.DeliverNewPolicy,
		InactiveThreshold: 24 * 3 * time.Hour,
	})
	if err != nil {
		return fmt.Errorf("natsx: create consumer %s: %w", c.cfg.Durable, err)
	}
	log.Printf("natsx: consumer %s ready (subject=%s)", cons.CachedInfo().Name, c.cfg.Subject)

	iter, err := cons.Messages(jetstream.PullMaxMessages(c.cfg.MaxPullBatch))
	if err != nil {
		return fmt.Errorf("natsx: messages iter: %w", err)
	}

	go c.run(ctx, iter, handle)
	return nil
}

func (c *Consumer) run(ctx context.Context, iter jetstream.MessagesContext, handle func(data []byte)) {
	var wg sync.WaitGroup
	defer wg.Wait()
	defer iter.Stop()

	go func() {
		<-ctx.Done()
		iter.Stop()
	}()

	log.Println("natsx: listening for messages")
	for {
		msg, err := iter.Next()
		if err != nil {
			log.Printf("natsx: iterator stopped: %v", err)
			return
		}
		if meta, mErr := msg.Metadata(); mErr == nil && meta != nil {
			log.Printf("natsx: received message subject=%s seq=%d", c.cfg.Subject, meta.Sequence.Stream)
		}

		wg.Add(1)
		go func(m jetstream.Msg) {
			defer wg.Done()
			handle(m.Data())
			_ = m.Ack()
		}(msg)
	}
}
