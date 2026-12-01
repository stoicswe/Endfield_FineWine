/* d3d12-timestamps: a timestamp query heap larger than one Metal counter heap.
 *
 * Unreal Engine 5 makes a D3D12 timestamp query heap of 8192 entries at start. Metal gives
 * one timestamp counter heap at most 4096, so KosmicKrisp failed vkCreateQueryPool,
 * vkd3d-proton returned E_OUTOFMEMORY and the game stopped with "Out of video memory trying
 * to allocate a rendering resource" (Metal Gear Solid Delta). patches/kosmickrisp/0035 splits
 * the pool over several counter heaps.
 *
 * Makes an 8192-entry heap, writes timestamps at entries in both halves (the last of the first
 * Metal heap, entries of the second), resolves them and checks that every one is non-zero and
 * that they do not go backwards. Prints "d3d12-timestamps: ok".
 *
 * Only three writes: with KosmicKrisp 0001-0035, in one command list with no other GPU work,
 * only the first four timestamp writes land and later ones resolve to 0, in a heap of any size
 * (seen 2026-12-01, not fixed).
 */
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <stdio.h>

#define HEAP_COUNT 8192

static int fail(const char *what, HRESULT hr)
{
    printf("d3d12-timestamps: %s failed 0x%08lx\n", what, (unsigned long)hr);
    return 1;
}

int main(void)
{
    static const UINT entries[] = { 4095, 4097, 8191 };
    const UINT n = sizeof(entries) / sizeof(entries[0]);
    D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
    D3D12_QUERY_HEAP_DESC hd = { D3D12_QUERY_HEAP_TYPE_TIMESTAMP, HEAP_COUNT, 0 };
    D3D12_HEAP_PROPERTIES rb = { D3D12_HEAP_TYPE_READBACK };
    D3D12_RESOURCE_DESC bd = { D3D12_RESOURCE_DIMENSION_BUFFER, 0, HEAP_COUNT * sizeof(UINT64), 1, 1, 1,
                               DXGI_FORMAT_UNKNOWN, { 1, 0 }, D3D12_TEXTURE_LAYOUT_ROW_MAJOR };
    ID3D12Device *device; ID3D12CommandQueue *queue; ID3D12CommandAllocator *alloc;
    ID3D12GraphicsCommandList *list; ID3D12QueryHeap *heap; ID3D12Resource *buf; ID3D12Fence *fence;
    UINT64 freq = 0, *v; D3D12_RANGE r = { 0, HEAP_COUNT * sizeof(UINT64) };
    HANDLE ev; HRESULT hr; UINT i; int bad = 0;

    if (FAILED(hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device)))
        return fail("D3D12CreateDevice", hr);
    if (FAILED(hr = ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue)))
        return fail("CreateCommandQueue", hr);
    if (FAILED(hr = ID3D12Device_CreateQueryHeap(device, &hd, &IID_ID3D12QueryHeap, (void **)&heap)))
        return fail("CreateQueryHeap (8192 timestamps)", hr);
    printf("timestamp query heap of %u: made\n", HEAP_COUNT);
    if (FAILED(hr = ID3D12Device_CreateCommittedResource(device, &rb, D3D12_HEAP_FLAG_NONE, &bd,
            D3D12_RESOURCE_STATE_COPY_DEST, NULL, &IID_ID3D12Resource, (void **)&buf)))
        return fail("CreateCommittedResource", hr);
    ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&alloc);
    ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, NULL,
            &IID_ID3D12GraphicsCommandList, (void **)&list);

    for (i = 0; i < n; i++)
        ID3D12GraphicsCommandList_EndQuery(list, heap, D3D12_QUERY_TYPE_TIMESTAMP, entries[i]);
    for (i = 0; i < n; i++)
        ID3D12GraphicsCommandList_ResolveQueryData(list, heap, D3D12_QUERY_TYPE_TIMESTAMP, entries[i], 1,
                buf, entries[i] * sizeof(UINT64));
    ID3D12GraphicsCommandList_Close(list);
    ID3D12CommandQueue_ExecuteCommandLists(queue, 1, (ID3D12CommandList **)&list);

    ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence);
    ev = CreateEventA(NULL, FALSE, FALSE, NULL);
    ID3D12CommandQueue_Signal(queue, fence, 1);
    ID3D12Fence_SetEventOnCompletion(fence, 1, ev);
    if (WaitForSingleObject(ev, 10000) != WAIT_OBJECT_0) { printf("d3d12-timestamps: GPU did not finish\n"); return 1; }

    ID3D12CommandQueue_GetTimestampFrequency(queue, &freq);
    if (FAILED(hr = ID3D12Resource_Map(buf, 0, &r, (void **)&v))) return fail("Map", hr);
    for (i = 0; i < n; i++)
    {
        UINT64 t = v[entries[i]];
        printf("entry %u: %llu\n", entries[i], (unsigned long long)t);
        if (!t) { printf("d3d12-timestamps: entry %u is 0\n", entries[i]); bad = 1; }
        if (i && t < v[entries[i - 1]]) { printf("d3d12-timestamps: entry %u goes backwards\n", entries[i]); bad = 1; }
    }
    ID3D12Resource_Unmap(buf, 0, NULL);
    printf("timestamp frequency: %llu\n", (unsigned long long)freq);

    ID3D12Fence_Release(fence); ID3D12GraphicsCommandList_Release(list); ID3D12CommandAllocator_Release(alloc);
    ID3D12Resource_Release(buf); ID3D12QueryHeap_Release(heap); ID3D12CommandQueue_Release(queue);
    ID3D12Device_Release(device);
    if (bad) return 1;
    printf("d3d12-timestamps: ok\n");
    return 0;
}
