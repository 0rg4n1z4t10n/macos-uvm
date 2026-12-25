// uvm's web requests and Keychain entries, by macOS's own Foundation and Security, behind plain C (uvm_http.h, uvm_keychain.h).
#include "apple.h"
#include <uvm_http.h>
#include <uvm_keychain.h>

// Looked up by name, as the classes have moved between frameworks from one macOS to another.
#define CLASS(name) objc_getClass(#name)

static NSString *string(const char *s) { return [CLASS(NSString) stringWithUTF8String:s ? s : ""]; }

static void with_message(NSURL *url, NSString *method, NSDictionary<NSString *, NSString *> *headers, void (^use)(const uvm_http_message *)) {
  NSArray<NSString *> *names = headers.allKeys;
  int count = (int)names.count;
  const char **list = calloc((size_t)(2 * count + 1), sizeof(*list));
  for (int i = 0; i < count; i++) {
    list[2 * i] = names[(NSUInteger)i].UTF8String;
    list[2 * i + 1] = headers[names[(NSUInteger)i]].UTF8String;
  }
  const char *address = url.absoluteString.UTF8String;
  use(&(uvm_http_message){.method = method ? method.UTF8String : "GET", .url = address ? address : "", .headers = list, .header_count = count});
  free(list);
}

static void apply(const uvm_http_message *m, NSMutableURLRequest *to) {
  to.URL = [CLASS(NSURL) URLWithString:string(m->url)];
  to.HTTPMethod = string(m->method);
  for (int i = 0; i < m->header_count; i++) [to setValue:string(m->headers[2 * i + 1]) forHTTPHeaderField:string(m->headers[2 * i])];
}

@interface UVMRequest : NSObject {
 @public
  uvm_http_calls calls;
  void *me;
}
@end
@implementation UVMRequest
@end

static char request_key;
static UVMRequest *request_of(NSURLSessionTask *task) { return objc_getAssociatedObject(task, &request_key); }

typedef void (^Redirected)(const uvm_http_message *);
typedef void (^Decided)(int);
static void redirected(void *to, const uvm_http_message *next) { ((__bridge_transfer Redirected)to)(next); }
static void decided(void *to, int go_on) { ((__bridge_transfer Decided)to)(go_on); }

@interface UVMDelegate : NSObject
@end
@implementation UVMDelegate
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)next completionHandler:(void (^)(NSURLRequest *))done {
  UVMRequest *r = request_of(task);
  Redirected answer = ^(const uvm_http_message *m) {
    if (!m) return done(nil);
    NSMutableURLRequest *changed = [next mutableCopy];
    NSArray<NSString *> *names = next.allHTTPHeaderFields.allKeys;
    for (NSUInteger i = 0; i < names.count; i++) [changed setValue:nil forHTTPHeaderField:names[i]];
    apply(m, changed);
    done(changed);
  };
  with_message(next.URL, next.HTTPMethod, next.allHTTPHeaderFields, ^(const uvm_http_message *m) {
    r->calls.redirect(r->me, (int)response.statusCode, m, redirected, (__bridge_retained void *)answer);
  });
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionTask *)task didReceiveResponse:(NSHTTPURLResponse *)response completionHandler:(void (^)(NSInteger))done {
  UVMRequest *r = request_of(task);
  Decided answer = ^(int go_on) { done(go_on ? 1 : 0); };
  with_message(response.URL, nil, response.allHeaderFields, ^(const uvm_http_message *m) {
    r->calls.response(r->me, (int)response.statusCode, m, decided, (__bridge_retained void *)answer);
  });
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionTask *)task didReceiveData:(NSData *)data {
  UVMRequest *r = request_of(task);
  [data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) { r->calls.data(r->me, bytes, range.length); }];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  UVMRequest *r = request_of(task);
  r->calls.end(r->me, (int)error.code, error.localizedDescription.UTF8String);
}
@end

uvm_http_session_t *uvm_http_session(const uvm_http_settings *settings) {
  @autoreleasepool {
    NSURLSessionConfiguration *c = [CLASS(NSURLSessionConfiguration) ephemeralSessionConfiguration];
    c.timeoutIntervalForRequest = settings->request_timeout;
    c.timeoutIntervalForResource = settings->resource_timeout;
    c.HTTPMaximumConnectionsPerHost = settings->connections;
    if (!settings->cookies) {
      c.HTTPShouldSetCookies = NO;
      c.HTTPCookieStorage = nil;
    }
    return (__bridge_retained void *)[CLASS(NSURLSession) sessionWithConfiguration:c delegate:[UVMDelegate new] delegateQueue:nil];
  }
}

void uvm_http_session_end(uvm_http_session_t *session, int cancel) {
  NSURLSession *s = (__bridge NSURLSession *)(void *)session;
  if (cancel) [s invalidateAndCancel];
  else [s finishTasksAndInvalidate];
}

void uvm_http_session_free(uvm_http_session_t *session) {
  NSURLSession *s = (__bridge_transfer NSURLSession *)(void *)session;
  [s finishTasksAndInvalidate];
}

uvm_http_task_t *uvm_http_start(uvm_http_session_t *session, const uvm_http_message *m, const uvm_http_calls *calls, void *me) {
  @autoreleasepool {
    NSMutableURLRequest *request = [CLASS(NSMutableURLRequest) requestWithURL:[CLASS(NSURL) URLWithString:string(m->url)]];
    apply(m, request);
    request.timeoutInterval = m->timeout;
    if (m->has_body) request.HTTPBody = [CLASS(NSData) dataWithBytes:m->body length:m->body_size];
    NSURLSessionTask *task = [(__bridge NSURLSession *)(void *)session dataTaskWithRequest:request];
    UVMRequest *r = [UVMRequest new];
    r->calls = *calls;
    r->me = me;
    objc_setAssociatedObject(task, &request_key, r, OBJC_ASSOCIATION_RETAIN);
    [task resume];
    return (__bridge_retained void *)task;
  }
}

void uvm_http_cancel(uvm_http_task_t *task) { [(__bridge NSURLSessionTask *)(void *)task cancel]; }
void uvm_http_free(uvm_http_task_t *task) {
  NSURLSessionTask *gone __attribute__((unused)) = (__bridge_transfer NSURLSessionTask *)(void *)task;
}

#define KEY(name) (__bridge id)(name)
static NSDictionary *entry(const char *server, const char *label, id key, id value, id key2, id value2) {
  id keys[] = {KEY(kSecClass), KEY(kSecAttrServer), KEY(kSecAttrLabel), key, key2}, values[] = {KEY(kSecClassInternetPassword), string(server), string(label), value, value2};
  return [CLASS(NSDictionary) dictionaryWithObjects:values forKeys:keys count:key ? 5 : 3];
}

int uvm_keychain_add(const char *server, const char *label, const char *account, const void *secret, size_t size) {
  @autoreleasepool {
    return SecItemAdd((__bridge CFDictionaryRef)entry(server, label, KEY(kSecAttrAccount), string(account), KEY(kSecValueData), [CLASS(NSData) dataWithBytes:secret length:size]), NULL);
  }
}

int uvm_keychain_find(const char *server, const char *label, char **account, void **secret, size_t *size) {
  @autoreleasepool {
    CFTypeRef found = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)entry(server, label, KEY(kSecReturnAttributes), KEY(kCFBooleanTrue), KEY(kSecReturnData), KEY(kCFBooleanTrue)), &found);
    if (status) return status;
    NSDictionary *item = (__bridge_transfer NSDictionary *)found;
    const char *name = [(NSString *)item[KEY(kSecAttrAccount)] UTF8String];
    NSData *data = item[KEY(kSecValueData)];
    *account = strdup(name ? name : "");
    *size = data.length;
    *secret = malloc(data.length + 1);
    memcpy(*secret, data.bytes, data.length);
    return 0;
  }
}

int uvm_keychain_delete(const char *server, const char *label) {
  @autoreleasepool {
    return SecItemDelete((__bridge CFDictionaryRef)entry(server, label, nil, nil, nil, nil));
  }
}
