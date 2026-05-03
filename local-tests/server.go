package main

import (
	"fmt"
	"net/http"
	"time"
)

func delayedResponse(w http.ResponseWriter, r *http.Request) {
	time.Sleep(1 * time.Minute) // Sleep for 1 minute
	fmt.Fprintf(w, "This response was delayed by 1 minute!")
	w.WriteHeader(http.StatusOK)
}

func quickResponse(w http.ResponseWriter, r *http.Request) {
	time.Sleep(1 * time.Second) // Sleep for 1 second
	fmt.Fprintf(w, "This response was delayed by 1 second!")
	w.WriteHeader(http.StatusOK)
}

func main() {
	http.HandleFunc("/delayed", delayedResponse) // This endpoint delays for 1 minute before responding
	http.HandleFunc("/quick", quickResponse)     // This endpoint delays for 1 second before responding

	fmt.Println("Server starting on port 8080...")
	if err := http.ListenAndServe(":8080", nil); err != nil {
		fmt.Println(err)
	}
}
