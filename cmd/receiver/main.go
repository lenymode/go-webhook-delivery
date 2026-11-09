package main
import("log";"github.com/example/go-webhook-delivery/internal/app")
func main(){ctx,cancel:=app.Context();defer cancel();c:=app.ConfigFromEnv();db,e:=app.Open(ctx,c);if e!=nil{log.Fatal(e)};defer db.Close();if e=app.Serve(ctx,c.ReceiverAddr,app.Receiver{DB:db,C:c}.Handler());e!=nil{log.Fatal(e)}}
