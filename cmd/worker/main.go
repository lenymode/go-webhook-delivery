package main
import("log";"github.com/example/go-webhook-delivery/internal/app")
func main(){ctx,cancel:=app.Context();defer cancel();c:=app.ConfigFromEnv();db,e:=app.Open(ctx,c);if e!=nil{log.Fatal(e)};defer db.Close();log.Print("worker started");app.RunWorker(ctx,db,c)}
