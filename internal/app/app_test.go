package app
import("testing";"time")
func TestSignature(t *testing.T){b:=[]byte(`{"x":1}`);ts:="1700000000";s:=Sign("secret",ts,b);now:=time.Unix(1700000000,0);if !Verify("secret",ts,s,b,now,time.Minute){t.Fatal("valid rejected")};if Verify("secret",ts,s,[]byte(`{"x":2}`),now,time.Minute){t.Fatal("tamper accepted")}}
func TestRetryable(t *testing.T){for _,s:=range []int{408,429,500,503}{if !Retryable(s,nil){t.Fatalf("%d",s)}};if Retryable(400,nil)||Retryable(404,nil){t.Fatal("terminal classified retryable")}}
func TestBackoff(t *testing.T){same:=func(d time.Duration)time.Duration{return d};if Backoff(1,time.Second,3*time.Second,same)!=time.Second||Backoff(4,time.Second,3*time.Second,same)!=3*time.Second{t.Fatal("unexpected backoff")}}
