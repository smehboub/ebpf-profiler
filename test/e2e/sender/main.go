package main

import (
	"context"
	"encoding/hex"
	"flag"
	"fmt"
	"log"
	"time"

	colprofilespb "go.opentelemetry.io/proto/otlp/collector/profiles/v1development"
	commonpb "go.opentelemetry.io/proto/otlp/common/v1"
	profilespb "go.opentelemetry.io/proto/otlp/profiles/v1development"
	resourcepb "go.opentelemetry.io/proto/otlp/resource/v1"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
)

func main() {
	endpoint := flag.String("endpoint", "127.0.0.1:4317", "OTLP gRPC endpoint")
	spanA := flag.String("span-a", "aaaaaaaaaaaaaaaa", "8-byte hex span ID for org-a")
	spanB := flag.String("span-b", "bbbbbbbbbbbbbbbb", "8-byte hex span ID for org-b")
	flag.Parse()

	spanABytes, err := hex.DecodeString(*spanA)
	if err != nil || len(spanABytes) != 8 {
		log.Fatalf("invalid span-a hex %q: %v", *spanA, err)
	}
	spanBBytes, err := hex.DecodeString(*spanB)
	if err != nil || len(spanBBytes) != 8 {
		log.Fatalf("invalid span-b hex %q: %v", *spanB, err)
	}

	nowNano := uint64(time.Now().UnixNano())
	durationNano := uint64(10 * time.Second)

	// Build a single conformant ProfilesDictionary shared by all 3 profiles
	// in a single ExportProfilesServiceRequest batch.
	// Index 0 of every table MUST be its zero value.
	dict := &profilespb.ProfilesDictionary{
		MappingTable:   []*profilespb.Mapping{{}},
		StringTable:    []string{""},
	}

	addStr := func(s string) int32 {
		dict.StringTable = append(dict.StringTable, s)
		return int32(len(dict.StringTable) - 1)
	}

	// Strings 1..4: sample/period types
	samplesStr := addStr("samples")
	countStr := addStr("count")
	cpuStr := addStr("cpu")
	nanosStr := addStr("nanoseconds")

	// Tenant-specific functions, locations, stacks, links, and dictionary attributes
	fnAStr := addStr("func_org_a")
	fnBStr := addStr("func_org_b")
	fnDefStr := addStr("func_default")

	keyTenantStr := addStr("tenant.marker")

	// Dictionary functions 1..3
	dict.FunctionTable = []*profilespb.Function{
		{},
		{NameStrindex: fnAStr, SystemNameStrindex: fnAStr},
		{NameStrindex: fnBStr, SystemNameStrindex: fnBStr},
		{NameStrindex: fnDefStr, SystemNameStrindex: fnDefStr},
	}

	// Dictionary locations 1..3
	dict.LocationTable = []*profilespb.Location{
		{},
		{Lines: []*profilespb.Line{{FunctionIndex: 1, Line: 10}}},
		{Lines: []*profilespb.Line{{FunctionIndex: 2, Line: 20}}},
		{Lines: []*profilespb.Line{{FunctionIndex: 3, Line: 30}}},
	}

	// Dictionary stacks 1..3
	dict.StackTable = []*profilespb.Stack{
		{},
		{LocationIndices: []int32{1}},
		{LocationIndices: []int32{2}},
		{LocationIndices: []int32{3}},
	}

	// Dictionary links 1..2 (index 0 = unset)
	traceA := []byte{1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1}
	traceB := []byte{2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2}
	dict.LinkTable = []*profilespb.Link{
		{},
		{TraceId: traceA, SpanId: spanABytes},
		{TraceId: traceB, SpanId: spanBBytes},
	}

	// Dictionary attributes 1..3 (ensures each tenant has isolated dictionary attr entries)
	dict.AttributeTable = []*profilespb.KeyValueAndUnit{
		{},
		{KeyStrindex: keyTenantStr, Value: &commonpb.AnyValue{Value: &commonpb.AnyValue_StringValue{StringValue: "marker-org-a"}}},
		{KeyStrindex: keyTenantStr, Value: &commonpb.AnyValue{Value: &commonpb.AnyValue_StringValue{StringValue: "marker-org-b"}}},
		{KeyStrindex: keyTenantStr, Value: &commonpb.AnyValue{Value: &commonpb.AnyValue_StringValue{StringValue: "marker-default"}}},
	}

	makeRP := func(serviceName, org string, stackIdx, linkIdx, attrIdx int32, value int64, pid byte) *profilespb.ResourceProfiles {
		attrs := []*commonpb.KeyValue{
			{
				Key:   "service.name",
				Value: &commonpb.AnyValue{Value: &commonpb.AnyValue_StringValue{StringValue: serviceName}},
			},
		}
		if org != "" {
			attrs = append(attrs, &commonpb.KeyValue{
				Key:   "k8s.namespace.labels.organization",
				Value: &commonpb.AnyValue{Value: &commonpb.AnyValue_StringValue{StringValue: org}},
			})
		}
		return &profilespb.ResourceProfiles{
			Resource: &resourcepb.Resource{Attributes: attrs},
			ScopeProfiles: []*profilespb.ScopeProfiles{
				{
					Profiles: []*profilespb.Profile{
						{
							ProfileId:    []byte{pid, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1},
							TimeUnixNano: nowNano,
							DurationNano: durationNano,
							SampleType:   &profilespb.ValueType{TypeStrindex: samplesStr, UnitStrindex: countStr},
							PeriodType:   &profilespb.ValueType{TypeStrindex: cpuStr, UnitStrindex: nanosStr},
							Period:       10_000_000,
							Samples: []*profilespb.Sample{
								{
									StackIndex:       stackIdx,
									LinkIndex:        linkIdx,
									AttributeIndices: []int32{attrIdx},
									Values:           []int64{value},
								},
							},
						},
					},
				},
			},
		}
	}

	req := &colprofilespb.ExportProfilesServiceRequest{
		Dictionary: dict,
		ResourceProfiles: []*profilespb.ResourceProfiles{
			makeRP("svc-org-a", "org-a", 1, 1, 1, 100, 0x0a),
			makeRP("svc-org-b", "org-b", 2, 2, 2, 200, 0x0b),
			makeRP("svc-default", "", 3, 0, 3, 50, 0x0d),
		},
	}

	conn, err := grpc.NewClient(*endpoint, grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		log.Fatalf("grpc.NewClient(%s): %v", *endpoint, err)
	}
	defer conn.Close()

	client := colprofilespb.NewProfilesServiceClient(conn)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	resp, err := client.Export(ctx, req)
	if err != nil {
		log.Fatalf("ExportProfilesServiceRequest failed: %v", err)
	}
	if resp.GetPartialSuccess() != nil && resp.GetPartialSuccess().GetRejectedProfiles() > 0 {
		log.Fatalf("Partial rejection: rejected=%d msg=%s",
			resp.GetPartialSuccess().GetRejectedProfiles(),
			resp.GetPartialSuccess().GetErrorMessage())
	}
	fmt.Printf("Sent single OTLP ExportProfilesServiceRequest with 3 resource profiles (org-a, org-b, default) to %s\n", *endpoint)
}
