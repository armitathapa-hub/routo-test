from math import asin, cos, radians, sin, sqrt

from django.db import transaction
from django.db.models import Q, Prefetch
from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView
from accounts.models import RouteUser
from journeys.models import Journey, LivePost
from profiles.models import DriverVehicle, Profile
from ride_requests.models import RideRequest
from ride_requests.services import decide_request


class PostInput(serializers.Serializer):
    origin = serializers.CharField(max_length=200)
    destination = serializers.CharField(max_length=200)
    departure = serializers.DateTimeField()
    latitude = serializers.FloatField(required=False, allow_null=True, min_value=-90, max_value=90)
    longitude = serializers.FloatField(required=False, allow_null=True, min_value=-180, max_value=180)
    fare = serializers.DecimalField(max_digits=10, decimal_places=2, min_value=0, default=0)

    def validate(self, data):
        if data["departure"] <= timezone.now():
            raise ValidationError("Set a future departure.")
        if data["origin"].casefold() == data["destination"].casefold():
            raise ValidationError("Choose a different destination.")
        return data


def display(user):
    profile = getattr(user, "profile", None)
    return profile.full_name if profile else "Student"


def render_post(post, viewer):
    ride = post.offer
    mine = post.owner_id == viewer.pk
    requests = list(ride.ride_requests.all()) if ride else []
    own = next((r for r in requests if r.passenger_id == viewer.pk), None)
    accepted = [r for r in requests if r.status == "accepted"]
    member = mine or (own is not None and own.status == "accepted")
    status = own.status if own else "available"
    if ride and mine and accepted:
        status = "accepted"
    if ride and ride.status in ("cancelled", "completed"):
        status = "declined" if ride.status == "cancelled" else "completed"
    return {
        "id": post.pk, "offer": post.offer_id, "host": display(post.owner),
        "mine": mine, "origin": post.origin, "destination": post.destination,
        "departure": post.departure, "latitude": post.latitude, "longitude": post.longitude,
        "vehicle": post.vehicle, "fare": post.fare,
        "seats": ride.available_seats if ride else 1,
        "capacity": ride.total_seats if ride else 1, "status": status,
        "room": str(post.room) if ride and member and accepted else None,
        "members": [display(r.passenger) for r in accepted] if member else [],
        "pending": [{"id": r.pk, "name": display(r.passenger), "fare": r.contribution}
                    for r in requests if mine and r.status == "pending"],
        "contribution": own.contribution if own else 0,
    }


class LiveFeed(APIView):
    def get(self, request):
        user = request.user
        available = Q(departure__gt=timezone.now()) & (
            Q(offer__status="open", offer__available_seats__gt=0) | Q(offer__isnull=True))
        posts = LivePost.objects.filter(fulfilled_by__isnull=True).filter(
            Q(owner=user) | Q(offer__ride_requests__passenger=user) | available
        ).distinct().select_related("owner__profile", "offer").prefetch_related(
            Prefetch("offer__ride_requests", queryset=RideRequest.objects.select_related("passenger__profile")))
        return Response({"success": True, "data": {"posts": [render_post(p, user) for p in posts]}})

    @transaction.atomic
    def post(self, request):
        form = PostInput(data=request.data)
        form.is_valid(raise_exception=True)
        values = form.validated_data
        owner = RouteUser.objects.select_for_update().get(pk=request.user.pk)
        profile = Profile.objects.filter(user=owner).first()
        if not profile:
            raise ValidationError("Complete your profile first.")
        post, created = LivePost.objects.get_or_create(
            owner=owner, origin=values["origin"], destination=values["destination"],
            departure=values["departure"], defaults=values)
        if created and profile.is_driver:
            vehicle = DriverVehicle.objects.filter(user=owner).first()
            if not vehicle:
                raise ValidationError("Complete vehicle setup first.")
            seats = vehicle.capacity if vehicle.vehicle_type == "car" else 1
            post.offer = Journey.objects.create(driver=owner, origin=post.origin,
                destination=post.destination, departure_time=post.departure,
                total_seats=seats, available_seats=seats)
            post.vehicle = vehicle.vehicle_type.capitalize()
            post.save(update_fields=["offer", "vehicle"])
        return Response({"success": True, "data": {"id": post.pk}})


def compatible(offer, request):
    def normalize(text):
        return " ".join(text.casefold().split())

    if (normalize(offer.destination) != normalize(request.destination)
            or timezone.localdate(offer.departure) != timezone.localdate(request.departure)
            or abs((offer.departure - request.departure).total_seconds()) > 3600):
        return False
    coordinates = (offer.latitude, offer.longitude, request.latitude, request.longitude)
    if any(value is None for value in coordinates):
        return normalize(offer.origin) == normalize(request.origin)
    lat1, lon1, lat2, lon2 = map(radians, coordinates)
    arc = sin((lat2-lat1)/2)**2 + cos(lat1)*cos(lat2)*sin((lon2-lon1)/2)**2
    return 12742000 * asin(sqrt(min(1, arc))) <= 2000


class TakeFreeRequest(APIView):
    @transaction.atomic
    def post(self, request, pk):
        free = LivePost.objects.select_for_update().filter(pk=pk, offer__isnull=True).first()
        if not free:
            raise NotFound("Passenger request unavailable.")
        if free.fulfilled_by_id or free.departure <= timezone.now():
            raise ValidationError("This request is no longer open.")
        post = LivePost.objects.filter(pk=request.data.get("post"), owner=request.user,
                                       offer__isnull=False).first()
        if not post or free.owner_id == request.user.pk:
            raise PermissionDenied("Choose your own published driver offer.")
        ride = Journey.objects.select_for_update().get(pk=post.offer_id)
        if not compatible(post, free):
            raise ValidationError("Choose a matching offer.")
        entry, _ = RideRequest.objects.get_or_create(passenger=free.owner, journey=ride)
        if entry.status != "accepted":
            decide_request(request_id=entry.pk, driver=request.user, accept=True)
        free.fulfilled_by = ride
        free.save(update_fields=["fulfilled_by"])
        return Response({"success": True, "data": {"id": post.pk}})
