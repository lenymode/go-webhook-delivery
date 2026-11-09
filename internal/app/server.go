package app

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func Context() (context.Context,context.CancelFunc) { return signal.NotifyContext(context.Background(),os.Interrupt,syscall.SIGTERM) }
func Serve(ctx context.Context,addr string,h http.Handler) error { s:=&http.Server{Addr:addr,Handler:h,ReadHeaderTimeout:5*time.Second}; go func(){<-ctx.Done(); c,cancel:=context.WithTimeout(context.Background(),5*time.Second);defer cancel();s.Shutdown(c)}(); slog.Info("listening","address",addr); e:=s.ListenAndServe();if errors.Is(e,http.ErrServerClosed){return nil};return e }
